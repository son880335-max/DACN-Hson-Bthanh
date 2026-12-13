import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { Actor, requireAdmin, requireRole } from '../auth/auth.service.js';
import { recordAccessAudit } from '../common/audit.js';
import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';
import { DEFAULT_PAGE_SIZE, normalizePageLimit } from '../common/pagination.js';
import { provinceShortName, vietnamProvinceBounds, vietnamProvinces, VietnamProvince } from '../common/vietnam-regions.js';

const offlineConflictSchema = z.object({
  taskId: z.string().uuid(),
  operationId: z.string().uuid(),
  action: z.string().trim().min(1).max(80),
  payload: z.record(z.string(), z.unknown()).optional(),
  clientActionAt: z.string().datetime().optional(),
  conflictReason: z.string().trim().min(1).max(500),
});

const resolveConflictSchema = z.object({
  note: z.string().trim().max(500).optional(),
});

export async function getRescueOfflineBundle(db: Database, actor: Actor, rawProvince?: string) {
  requireRole(actor, 'rescue');
  const trimmedProv = (rawProvince ?? '').trim();
  const province: VietnamProvince | null = trimmedProv
    ? (vietnamProvinces.includes(trimmedProv as VietnamProvince) ? (trimmedProv as VietnamProvince) : null)
    : null;
  if (trimmedProv && !province) {
    throw new ApiError(422, 'INVALID_PROVINCE', 'Tỉnh/thành phố không hợp lệ.');
  }

  const tasksResult = await db.pool.query(
    `SELECT r.id, r.owner_id, r.revision, r.stage, r.verification, r.data,
       r.is_emergency, r.legal_basis,
       r.latitude, r.longitude, r.created_at, r.updated_at,
       owner.display_name AS owner_name, owner.phone,
       coalesce(a.progress, 'accepted') AS status
     FROM relief_requests r
     JOIN accounts owner ON owner.id = r.owner_id
     JOIN assignments a ON a.request_id = r.id AND a.ended_at IS NULL
     WHERE a.rescuer_id = $1
       AND r.primary_request_id IS NULL
       AND r.stage = 'accepted'
       AND r.verification <> 'invalid'
     ORDER BY r.is_emergency DESC, r.updated_at DESC
     LIMIT 50`,
    [actor.id],
  );

  for (const row of tasksResult.rows) {
    await recordAccessAudit(db, actor, row.id, row.owner_id, 'offline_bundle_download');
  }

  const hazardsResult = province
    ? await db.pool.query(
        `SELECT id, title, severity, kind, province, latitude, longitude, radius_metres, description, evidence_ids, updated_at
         FROM flood_hazards
         WHERE active = true AND (province = '' OR province = $1)
         ORDER BY updated_at DESC
         LIMIT 200`,
        [province],
      )
    : await db.pool.query(
        `SELECT id, title, severity, kind, province, latitude, longitude, radius_metres, description, evidence_ids, updated_at
         FROM flood_hazards
         WHERE active = true
         ORDER BY updated_at DESC
         LIMIT 200`,
      );

  let availableRows: any[] = [];
  if (province) {
    const b = vietnamProvinceBounds[province];
    const shortName = provinceShortName(province);
    const availableResult = await db.pool.query(
      `SELECT r.id, r.owner_id, r.revision, r.stage, r.verification, r.data,
         r.is_emergency, r.legal_basis,
         r.latitude, r.longitude, r.created_at, r.updated_at,
         owner.display_name AS owner_name, owner.phone
       FROM relief_requests r
       JOIN accounts owner ON owner.id = r.owner_id
       LEFT JOIN assignments a ON a.request_id = r.id AND a.ended_at IS NULL
       WHERE r.stage = 'waiting'
         AND (r.verification = 'valid' OR (r.is_emergency AND r.verification <> 'invalid'))
         AND r.primary_request_id IS NULL
         AND a.rescuer_id IS NULL
         AND (
           (r.latitude BETWEEN $1 AND $2 AND r.longitude BETWEEN $3 AND $4)
           OR strpos(lower(coalesce(r.data->>'address', '')), lower($5)) > 0
         )
       ORDER BY r.is_emergency DESC,
         CASE r.data->>'urgency' WHEN 'Khẩn cấp' THEN 0 WHEN 'Cao' THEN 1 ELSE 2 END ASC,
         r.created_at DESC
       LIMIT 50`,
      [b.minLat, b.maxLat, b.minLon, b.maxLon, shortName],
    );
    availableRows = availableResult.rows;
    for (const row of availableRows) {
      await recordAccessAudit(db, actor, row.id, row.owner_id, 'offline_bundle_download');
    }
  }

  const generatedAt = new Date();
  const piiExpiresAt = new Date(generatedAt.getTime() + 24 * 60 * 60 * 1000);

  const mapTask = (row: any, status: string) => ({
    id: row.id,
    revision: row.revision,
    status,
    verification: row.verification,
    people: row.data.people,
    types: row.data.types,
    urgency: row.data.urgency,
    isEmergency: Boolean(row.is_emergency),
    legalBasis: row.legal_basis ?? 'consent',
    region: row.data.address,
    data: row.data,
    contact: {
      name: row.owner_name,
      phone: row.phone,
    },
    location: {
      latitude: Number(row.latitude),
      longitude: Number(row.longitude),
    },
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    expiresAt: piiExpiresAt.toISOString(),
  });

  return {
    generatedAt: generatedAt.toISOString(),
    province: province ?? '',
    piiExpiresHours: 24,
    piiExpiresAt: piiExpiresAt.toISOString(),
    tasks: tasksResult.rows.map(row => mapTask(row, row.status)),
    availableTasks: availableRows.map(row => mapTask(row, 'waiting')),
    hazards: hazardsResult.rows.map(h => ({
      id: h.id,
      title: h.title,
      severity: h.severity,
      kind: h.kind,
      province: h.province ?? '',
      latitude: Number(h.latitude),
      longitude: Number(h.longitude),
      radiusMetres: Number(h.radius_metres),
      description: h.description ?? '',
      evidenceIds: Array.isArray(h.evidence_ids) ? h.evidence_ids.map(String) : [],
      updatedAt: h.updated_at,
    })),
  };
}

export async function reportOfflineConflict(db: Database, actor: Actor, input: unknown) {
  requireRole(actor, 'rescue');
  const data = offlineConflictSchema.parse(input);
  const exists = await db.pool.query('SELECT id FROM relief_requests WHERE id = $1', [data.taskId]);
  if (!exists.rowCount) {
    throw new ApiError(404, 'REQUEST_NOT_FOUND', 'Không tìm thấy nhiệm vụ liên quan tới xung đột.');
  }

  const conflictId = randomUUID();
  const res = await db.pool.query(
    `INSERT INTO offline_conflict_logs
       (id, task_id, rescuer_id, operation_id, action, payload, client_action_at, conflict_reason)
     VALUES ($1, $2, $3, $4, $5, $6::jsonb, $7, $8)
     ON CONFLICT (rescuer_id, operation_id)
     DO UPDATE SET conflict_reason = EXCLUDED.conflict_reason
     RETURNING id, resolution_status, created_at`,
    [
      conflictId,
      data.taskId,
      actor.id,
      data.operationId,
      data.action,
      JSON.stringify(data.payload ?? {}),
      data.clientActionAt ?? null,
      data.conflictReason,
    ],
  );

  await db.pool.query(
    `INSERT INTO notices(account_id, request_id, kind, message)
     SELECT id, $1, 'offline.conflict', $2
     FROM accounts
     WHERE role = 'admin' AND locked_at IS NULL AND 'requests:read' = ANY(permissions)`,
    [data.taskId, `Xung đột đồng bộ ngoại tuyến từ ${actor.displayName}: ${data.conflictReason}`],
  );

  return {
    id: res.rows[0].id,
    status: res.rows[0].resolution_status,
    createdAt: res.rows[0].created_at,
  };
}

export async function adminListOfflineConflicts(
  db: Database,
  actor: Actor,
  status?: string,
  before?: string,
  limit?: unknown,
) {
  requireAdmin(actor, 'requests:read');
  const filterStatus = status === 'resolved' ? 'resolved' : status === 'all' ? null : 'pending';
  const cursor = before?.trim() ? z.string().uuid().parse(before.trim()) : null;
  const pageSize = normalizePageLimit(limit, DEFAULT_PAGE_SIZE, 50);

  const [countRes, res] = await Promise.all([
    cursor === null
      ? db.pool.query(
          `SELECT COUNT(*)::int AS total FROM offline_conflict_logs WHERE ($1::text IS NULL OR resolution_status = $1)`,
          [filterStatus],
        )
      : Promise.resolve(null),
    db.pool.query(
      `SELECT c.id, c.task_id, c.rescuer_id, c.operation_id, c.action, c.payload,
         c.client_action_at, c.conflict_reason, c.resolution_status,
         c.resolved_by, c.resolved_at, c.resolution_note, c.created_at,
         t.display_name AS rescuer_name, t.phone AS rescuer_phone,
         r.revision AS current_revision, r.stage AS current_stage
       FROM offline_conflict_logs c
       JOIN accounts t ON t.id = c.rescuer_id
       JOIN relief_requests r ON r.id = c.task_id
       WHERE ($1::text IS NULL OR c.resolution_status = $1)
         AND ($2::uuid IS NULL OR (c.created_at, c.id) < (SELECT created_at, id FROM offline_conflict_logs WHERE id = $2))
       ORDER BY c.created_at DESC, c.id DESC
       LIMIT $3`,
      [filterStatus, cursor, pageSize + 1],
    ),
  ]);

  const rows = res.rows.slice(0, pageSize);
  return {
    items: rows.map(row => ({
      id: row.id,
      taskId: row.task_id,
      rescuerId: row.rescuer_id,
      rescuerName: row.rescuer_name,
      rescuerPhone: row.rescuer_phone,
      operationId: row.operation_id,
      action: row.action,
      payload: row.payload,
      clientActionAt: row.client_action_at,
      conflictReason: row.conflict_reason,
      resolutionStatus: row.resolution_status,
      resolvedBy: row.resolved_by,
      resolvedAt: row.resolved_at,
      resolutionNote: row.resolution_note,
      currentRevision: row.current_revision,
      currentStage: row.current_stage,
      createdAt: row.created_at,
    })),
    nextCursor: res.rows.length > pageSize ? String(rows.at(-1).id) : null,
    ...(countRes ? { total: Number(countRes.rows[0]?.total ?? rows.length) } : {}),
  };
}

export async function adminResolveOfflineConflict(
  db: Database,
  actor: Actor,
  conflictId: string,
  input: unknown,
) {
  requireAdmin(actor, 'requests:review');
  const parsedId = z.string().uuid().parse(conflictId);
  const body = resolveConflictSchema.parse(input ?? {});
  const res = await db.pool.query(
    `UPDATE offline_conflict_logs
     SET resolution_status = 'resolved',
         resolved_by = $2,
         resolved_at = clock_timestamp(),
         resolution_note = $3
     WHERE id = $1
     RETURNING id, rescuer_id, resolution_status, resolved_at, resolution_note`,
    [parsedId, actor.id, body.note ?? 'Đã đối soát xong'],
  );
  if (!res.rowCount) {
    throw new ApiError(404, 'CONFLICT_NOT_FOUND', 'Không tìm thấy bản ghi xung đột ngoại tuyến.');
  }
  await db.pool.query(
    `INSERT INTO admin_audit(actor_id, target_account_id, action, reason)
     VALUES ($1, $2, 'resolve_offline_conflict', $3)`,
    [actor.id, res.rows[0].rescuer_id, `${parsedId}: ${body.note ?? 'Đã đối soát xong'}`],
  );
  return {
    id: res.rows[0].id,
    resolutionStatus: res.rows[0].resolution_status,
    resolvedAt: res.rows[0].resolved_at,
    resolutionNote: res.rows[0].resolution_note,
  };
}
