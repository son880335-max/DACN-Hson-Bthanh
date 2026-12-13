import type { PoolClient } from 'pg';
import { Database } from './database.js';
import { ObjectStorage } from '../evidence/storage.js';

export interface MaintenanceResult {
  sessions: number;
  otpChallenges: number;
  operationReceipts: number;
  unlinkedEvidence: number;
  redactedRequests: number;
  purgedEvidence: number;
  dryRun: boolean;
}

export async function runMaintenance(
  db: Database,
  storage: ObjectStorage,
  options: { dryRun?: boolean; retentionDays?: number; piiRetentionDays?: number } = {},
): Promise<MaintenanceResult> {
  const dryRun = options.dryRun ?? false;
  const retentionDays = options.retentionDays ?? 30;
  const piiRetentionDays = options.piiRetentionDays ?? 90;

  const sessionsCondition = `
    (revoked_at IS NOT NULL AND revoked_at < clock_timestamp() - interval '7 days')
    OR (expires_at < clock_timestamp() - interval '7 days')
  `;

  const otpCondition = `
    (consumed_at IS NOT NULL AND consumed_at < clock_timestamp() - interval '7 days')
    OR (expires_at < clock_timestamp() - interval '7 days')
  `;

  const receiptsCondition = `created_at < clock_timestamp() - ($1 || ' days')::interval`;
  const evidenceCondition = `
    request_id IS NULL
    AND received_at < clock_timestamp() - interval '24 hours'
    AND (
      kind <> 'hazard'
      OR NOT EXISTS (
        SELECT 1 FROM flood_hazards h WHERE evidence.id = ANY(h.evidence_ids)
      )
    )
  `;
  const piiRedactCondition = `
    pii_redacted_at IS NULL
    AND (stage IN ('completed', 'cancelled') OR verification = 'invalid')
    AND updated_at < clock_timestamp() - ($1 || ' days')::interval
  `;
  const closedEvidenceCondition = `
    request_id IN (
      SELECT id FROM relief_requests
      WHERE (stage IN ('completed', 'cancelled') OR verification = 'invalid')
        AND updated_at < clock_timestamp() - ($1 || ' days')::interval
    )
  `;

  if (dryRun) {
    const [sessRes, otpRes, recRes, evRes, piiRes, closedEvRes] = await Promise.all([
      db.pool.query(`SELECT count(*)::int AS count FROM sessions WHERE ${sessionsCondition}`),
      db.pool.query(`SELECT count(*)::int AS count FROM otp_challenges WHERE ${otpCondition}`),
      db.pool.query(`SELECT count(*)::int AS count FROM operation_receipts WHERE ${receiptsCondition}`, [retentionDays]),
      db.pool.query(`SELECT count(*)::int AS count FROM evidence WHERE ${evidenceCondition}`),
      db.pool.query(`SELECT count(*)::int AS count FROM relief_requests WHERE ${piiRedactCondition}`, [piiRetentionDays]),
      db.pool.query(`SELECT count(*)::int AS count FROM evidence WHERE ${closedEvidenceCondition}`, [piiRetentionDays]),
    ]);

    return {
      sessions: sessRes.rows[0]?.count ?? 0,
      otpChallenges: otpRes.rows[0]?.count ?? 0,
      operationReceipts: recRes.rows[0]?.count ?? 0,
      unlinkedEvidence: evRes.rows[0]?.count ?? 0,
      redactedRequests: piiRes.rows[0]?.count ?? 0,
      purgedEvidence: closedEvRes.rows[0]?.count ?? 0,
      dryRun: true,
    };
  }

  const sessDel = await db.pool.query(`DELETE FROM sessions WHERE ${sessionsCondition}`);
  const sessionsCount = sessDel.rowCount ?? 0;

  const otpDel = await db.pool.query(`DELETE FROM otp_challenges WHERE ${otpCondition}`);
  const otpCount = otpDel.rowCount ?? 0;

  const recDel = await db.pool.query(`DELETE FROM operation_receipts WHERE ${receiptsCondition}`, [retentionDays]);
  const receiptsCount = recDel.rowCount ?? 0;

  const evRows = await db.pool.query(`SELECT id, storage_key FROM evidence WHERE ${evidenceCondition}`);
  const evidenceList = evRows.rows as Array<{ id: string; storage_key: string }>;

  for (const item of evidenceList) {
    await storage.delete(item.storage_key).catch(() => undefined);
    await storage.delete(`${item.id}.thumb.jpg`).catch(() => undefined);
  }

  if (evidenceList.length > 0) {
    const ids = evidenceList.map(e => e.id);
    await db.pool.query(`DELETE FROM evidence WHERE id = ANY($1::uuid[])`, [ids]);
  }

  // Bảo vệ dữ liệu cá nhân theo Luật BVDLCN 2025: ẩn địa chỉ chi tiết, mô tả, và tọa độ chính xác sau khi yêu cầu kết thúc quá thời hạn lưu trữ.
  const piiUpdate = await db.pool.query(
    `UPDATE relief_requests
     SET data = jsonb_set(
           jsonb_set(
             jsonb_set(
               data,
               '{address}', '"[Đã ẩn theo quy định lưu trữ]"'::jsonb, true
             ),
             '{landmark}', '""'::jsonb, true
           ),
           '{description}', '"[Đã ẩn sau thời hạn lưu trữ]"'::jsonb, true
         ) - 'specialNotes' - 'specialNeedsNote',
         latitude = ROUND(latitude::numeric, 2)::double precision,
         longitude = ROUND(longitude::numeric, 2)::double precision,
         pii_redacted_at = clock_timestamp()
     WHERE ${piiRedactCondition}`,
    [piiRetentionDays],
  );
  const redactedRequests = piiUpdate.rowCount ?? 0;

  const closedEvRows = await db.pool.query(
    `SELECT id, storage_key FROM evidence WHERE ${closedEvidenceCondition}`,
    [piiRetentionDays],
  );
  const closedEvidenceList = closedEvRows.rows as Array<{ id: string; storage_key: string }>;
  for (const item of closedEvidenceList) {
    await storage.delete(item.storage_key).catch(() => undefined);
    await storage.delete(`${item.id}.thumb.jpg`).catch(() => undefined);
  }
  if (closedEvidenceList.length > 0) {
    const ids = closedEvidenceList.map(e => e.id);
    await db.pool.query(`DELETE FROM evidence WHERE id = ANY($1::uuid[])`, [ids]);
  }

  return {
    sessions: sessionsCount,
    otpChallenges: otpCount,
    operationReceipts: receiptsCount,
    unlinkedEvidence: evidenceList.length,
    redactedRequests,
    purgedEvidence: closedEvidenceList.length,
    dryRun: false,
  };
}

export function startMaintenanceScheduler(
  db: Database,
  storage: ObjectStorage,
  options: { intervalHours: number; retentionDays?: number; piiRetentionDays?: number; initialDelayMs?: number },
): () => void {
  if (!Number.isFinite(options.intervalHours) || options.intervalHours <= 0) {
    return () => {};
  }
  const intervalMs = Math.round(options.intervalHours * 3_600_000);
  const initialDelayMs = options.initialDelayMs ?? 5 * 60_000;
  let running = false;
  let stopped = false;

  const execute = async () => {
    if (running || stopped) return;
    running = true;
    let lockClient: PoolClient | null = null;
    let locked = false;
    try {
      lockClient = await db.pool.connect();
      const lockRes = await lockClient.query(
        "SELECT pg_try_advisory_lock(hashtext('flood-relief-maintenance')) AS locked",
      );
      locked = Boolean(lockRes.rows[0]?.locked);
      if (!locked) return;
      const result = await runMaintenance(db, storage, {
        dryRun: false,
        retentionDays: options.retentionDays,
        piiRetentionDays: options.piiRetentionDays,
      });
      console.log(JSON.stringify({ event: 'maintenance_completed', ...result }));
    } catch (error) {
      console.warn(JSON.stringify({
        event: 'maintenance_failed',
        message: error instanceof Error ? error.message : String(error),
      }));
    } finally {
      if (lockClient) {
        if (locked) {
          await lockClient.query("SELECT pg_advisory_unlock(hashtext('flood-relief-maintenance'))").catch(() => undefined);
        }
        lockClient.release();
      }
      running = false;
    }
  };

  const initialTimer = setTimeout(() => { void execute(); }, initialDelayMs);
  initialTimer.unref();
  const periodicTimer = setInterval(() => { void execute(); }, intervalMs);
  periodicTimer.unref();

  return () => {
    stopped = true;
    clearTimeout(initialTimer);
    clearInterval(periodicTimer);
  };
}
