import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { Actor, requireAdmin, requireRole } from '../auth/auth.service.js';
import { AppConfig } from '../common/config.js';
import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';
import { DEFAULT_PAGE_SIZE, normalizePageLimit } from '../common/pagination.js';
import { PushService } from '../common/push.service.js';
import { findProvinceForCoordinates, vietnamProvinces } from '../common/vietnam-regions.js';

const emptyToUndefined = (v: unknown) => (typeof v === 'string' && v.trim() === '' ? undefined : v);

const hazardSchema = z.object({
  kind: z.enum(['flood_zone', 'road_blocked']).default('road_blocked'),
  severity: z.enum(['light', 'severe', 'danger']).default('danger'),
  title: z.string().trim().max(140).optional().default(''),
  description: z.string().trim().max(1000).default(''),
  province: z.union([z.enum(vietnamProvinces), z.literal('')]).default(''),
  latitude: z.coerce.number().min(-90).max(90),
  longitude: z.coerce.number().min(-180).max(180),
  radiusMetres: z.coerce.number().int().min(50).max(50000).default(500),
  evidenceIds: z.array(z.string().uuid()).max(3).default([]),
}).strict();

const hazardUpdateSchema = z.object({
  severity: z.enum(['light', 'severe', 'danger']).optional(),
  title: z.string().trim().min(2).max(140).optional(),
  description: z.string().trim().max(1000).optional(),
  radiusMetres: z.coerce.number().int().min(50).max(50000).optional(),
  active: z.boolean().optional(),
}).strict();

function slugifyProvince(name: string): string {
  return name
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/đ/g, 'd')
    .replace(/Đ/g, 'd')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-|-$/g, '');
}

export class MapService {
  constructor(
    private readonly db: Database,
    private readonly config: AppConfig,
    private readonly push?: PushService,
  ) {}

  private formatHazard(row: any) {
    return {
      id: row.id,
      kind: row.kind,
      severity: row.severity,
      title: row.title,
      description: row.description,
      province: row.province,
      latitude: Number(row.latitude),
      longitude: Number(row.longitude),
      radiusMetres: Number(row.radius_metres),
      evidenceIds: Array.isArray(row.evidence_ids) ? row.evidence_ids.map(String) : [],
      active: Boolean(row.active),
      createdAt: new Date(row.created_at).toISOString(),
      updatedAt: new Date(row.updated_at).toISOString(),
      deactivatedAt: row.deactivated_at ? new Date(row.deactivated_at).toISOString() : null,
    };
  }

  async publicOverview(input: unknown) {
    const f = z.object({
      severity: z.preprocess(emptyToUndefined, z.enum(['light', 'severe', 'danger']).optional()),
      province: z.preprocess(emptyToUndefined, z.string().trim().max(80).optional()),
    }).parse(input ?? {});

    const hazards = await this.db.pool.query(
      `SELECT * FROM flood_hazards
       WHERE active = true
         AND ($1::text IS NULL OR severity = $1)
         AND ($2::text IS NULL OR province = '' OR province = $2)
       ORDER BY updated_at DESC LIMIT 200`,
      [f.severity ?? null, f.province || null]
    );

    return {
      heatPoints: [],
      myRequest: null,
      hazards: hazards.rows.map(r => this.formatHazard(r)),
      generatedAt: new Date().toISOString(),
    };
  }

  async overview(actor: Actor, input: unknown) {
    const f = z.object({
      severity: z.preprocess(emptyToUndefined, z.enum(['light', 'severe', 'danger']).optional()),
      type: z.preprocess(emptyToUndefined, z.string().trim().min(1).max(60).optional()),
      urgency: z.preprocess(emptyToUndefined, z.string().trim().min(1).max(40).optional()),
      province: z.preprocess(emptyToUndefined, z.string().trim().max(80).optional()),
    }).parse(input ?? {});

    let heatPoints: Array<{
      latitude: number;
      longitude: number;
      requestCount: number;
      peopleCount: number;
      urgency: string;
    }> = [];
    let myRequest: {
      id: string;
      latitude: number;
      longitude: number;
      stage: string;
      urgency: string;
    } | null = null;

    if (actor.role === 'citizen') {
      // Người dân chỉ xem vùng ngập và vị trí yêu cầu của chính mình, không xem yêu cầu người khác.
      const own = await this.db.pool.query(
        `SELECT id, latitude, longitude, stage, data->>'urgency' AS urgency
         FROM relief_requests
         WHERE owner_id = $1
           AND stage IN ('waiting', 'accepted')
           AND verification <> 'invalid'
         ORDER BY created_at DESC
         LIMIT 1`,
        [actor.id]
      );
      if (own.rowCount) {
        const r = own.rows[0];
        myRequest = {
          id: r.id,
          latitude: Number(r.latitude),
          longitude: Number(r.longitude),
          stage: r.stage,
          urgency: (r.urgency ?? 'Cao').toString(),
        };
      }
    } else {
      // Đội cứu hộ và quản trị viên xem các cụm nhu cầu đã làm tròn ~1.1 km (US-061, US-102).
      const clusters = await this.db.pool.query(
        `SELECT
           ROUND(latitude::numeric, 2)::double precision AS lat,
           ROUND(longitude::numeric, 2)::double precision AS lon,
           COUNT(*)::int AS request_count,
           SUM(COALESCE((data->>'people')::int, 1))::int AS people_count,
           MAX(CASE data->>'urgency' WHEN 'Khẩn cấp' THEN 3 WHEN 'Cao' THEN 2 ELSE 1 END)::int AS max_urgency_rank
         FROM relief_requests
         WHERE stage IN ('waiting', 'accepted')
           AND verification <> 'invalid'
           AND primary_request_id IS NULL
           AND ($1::text IS NULL OR (data->'types') ? $1)
           AND ($2::text IS NULL OR data->>'urgency' = $2)
         GROUP BY 1, 2
         ORDER BY request_count DESC
         LIMIT 300`,
        [f.type ?? null, f.urgency ?? null]
      );
      heatPoints = clusters.rows.map(r => ({
        latitude: Number(r.lat),
        longitude: Number(r.lon),
        requestCount: r.request_count,
        peopleCount: r.people_count,
        urgency: r.max_urgency_rank === 3 ? 'Khẩn cấp' : r.max_urgency_rank === 2 ? 'Cao' : 'Trung bình',
      }));
    }

    const hazards = await this.db.pool.query(
      `SELECT * FROM flood_hazards
       WHERE active = true
         AND ($1::text IS NULL OR severity = $1)
         AND ($2::text IS NULL OR province = '' OR province = $2)
       ORDER BY updated_at DESC LIMIT 200`,
      [f.severity ?? null, f.province || null]
    );

    return {
      heatPoints,
      myRequest,
      hazards: hazards.rows.map(r => this.formatHazard(r)),
      generatedAt: new Date().toISOString(),
    };
  }

  async waitingTasksOnMap(actor: Actor) {
    requireRole(actor, 'rescue');
    const result = await this.db.pool.query(
      `SELECT r.id,
         ROUND(r.latitude::numeric, 2)::double precision AS lat,
         ROUND(r.longitude::numeric, 2)::double precision AS lon,
         r.data->>'urgency' AS urgency,
         r.data->'types' AS types,
         COALESCE((r.data->>'people')::int, 1) AS people
       FROM relief_requests r
       LEFT JOIN assignments a ON a.request_id = r.id AND a.ended_at IS NULL
       WHERE r.stage = 'waiting'
         AND (r.verification = 'valid' OR (r.is_emergency AND r.verification <> 'invalid'))
         AND r.primary_request_id IS NULL
         AND a.rescuer_id IS NULL
       ORDER BY r.created_at DESC
       LIMIT 100`
    );
    return {
      items: result.rows.map(r => ({
        id: r.id,
        latitude: Number(r.lat),
        longitude: Number(r.lon),
        urgency: r.urgency,
        types: r.types ?? [],
        people: Number(r.people),
      })),
    };
  }

  async listHazards(
    actor: Actor,
    includeInactive = false,
    opts?: { province?: string; before?: string; limit?: unknown }
  ) {
    const showAll = includeInactive && actor.role === 'admin' && actor.permissions.includes('requests:read');
    const pageSize = normalizePageLimit(opts?.limit, DEFAULT_PAGE_SIZE, 50);
    const cursor = opts?.before?.trim() ? z.string().uuid().parse(opts.before.trim()) : null;
    const province = opts?.province?.trim() || null;

    const [countRes, result] = await Promise.all([
      cursor === null
        ? this.db.pool.query(
            `SELECT COUNT(*)::int AS total FROM flood_hazards
             WHERE ($1::boolean = true OR active = true)
               AND ($2::text IS NULL OR province = '' OR province = $2)`,
            [showAll, province]
          )
        : Promise.resolve(null),
      this.db.pool.query(
        `SELECT * FROM flood_hazards
         WHERE ($1::boolean = true OR active = true)
           AND ($2::text IS NULL OR province = '' OR province = $2)
           AND ($3::uuid IS NULL OR (updated_at, id) < (SELECT updated_at, id FROM flood_hazards WHERE id = $3))
         ORDER BY updated_at DESC, id DESC
         LIMIT $4`,
        [showAll, province, cursor, pageSize + 1]
      ),
    ]);

    const rows = result.rows.slice(0, pageSize);
    return {
      items: rows.map(r => this.formatHazard(r)),
      nextCursor: result.rows.length > pageSize ? String(rows.at(-1).id) : null,
      ...(countRes ? { total: Number(countRes.rows[0]?.total ?? rows.length) } : {}),
    };
  }

  async createHazard(actor: Actor, input: unknown) {
    if (actor.role === 'admin') {
      requireAdmin(actor, 'requests:review');
    } else if (actor.role !== 'rescue') {
      throw new ApiError(403, 'FORBIDDEN', 'Chỉ đội cứu hộ hoặc quản trị viên được cập nhật vùng ngập và cảnh báo đường.');
    }
    const data = hazardSchema.parse(input);
    const resolvedProvince = data.province || findProvinceForCoordinates(data.latitude, data.longitude);
    const resolvedTitle = data.title.length >= 2
      ? data.title
      : (resolvedProvince
          ? `Khu vực nguy hiểm - ${resolvedProvince}`
          : `Khu vực nguy hiểm (${data.latitude.toFixed(4)}, ${data.longitude.toFixed(4)})`);
    const evidenceIds = [...new Set(data.evidenceIds)];
    const id = randomUUID();
    let alertPush: { accountIds: string[]; message: string } | null = null;
    const row = await this.db.transaction(async sql => {
      if (evidenceIds.length) {
        const allowedEv = await sql.query(
          `SELECT id FROM evidence WHERE id = ANY($1::uuid[]) AND owner_id = $2 AND kind = 'hazard' FOR UPDATE`,
          [evidenceIds, actor.id],
        );
        if (allowedEv.rowCount !== evidenceIds.length) {
          throw new ApiError(422, 'INVALID_EVIDENCE', 'Ảnh báo cáo khu vực nguy hiểm không hợp lệ.');
        }
      }
      const res = await sql.query(
        `INSERT INTO flood_hazards(id,kind,severity,title,description,province,latitude,longitude,radius_metres,evidence_ids,reported_by,updated_by)
         VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10::uuid[],$11,$11) RETURNING *`,
        [
          id, data.kind, data.severity, resolvedTitle, data.description, resolvedProvince,
          data.latitude, data.longitude, data.radiusMetres, evidenceIds, actor.id,
        ]
      );
      if (data.severity === 'danger') {
        const areaSuffix = resolvedProvince ? ` tại ${resolvedProvince}` : '';
        const detailSuffix = data.description ? `: ${data.description}` : '';
        const alertMessage = `Cảnh báo nguy hiểm${areaSuffix} - ${resolvedTitle}${detailSuffix}`.slice(0, 500);
        const inserted = await sql.query(
          `INSERT INTO notices(account_id, request_id, kind, message)
           SELECT a.id, NULL, 'flood_alert', $1
           FROM accounts a
           WHERE a.role = 'citizen'
             AND a.locked_at IS NULL
             AND a.deleted_at IS NULL
             AND a.phone_verified_at IS NOT NULL
             AND COALESCE((a.notification_preferences->>'floodAlerts')::boolean, true) = true
           ORDER BY
             CASE WHEN EXISTS (
               SELECT 1 FROM relief_requests r
               WHERE r.owner_id = a.id
                 AND r.stage IN ('waiting', 'accepted')
                 AND r.latitude BETWEEN $2 - 0.5 AND $2 + 0.5
                 AND r.longitude BETWEEN $3 - 0.5 AND $3 + 0.5
             ) THEN 0 ELSE 1 END ASC,
             a.created_at DESC
           LIMIT 5000
           RETURNING account_id`,
          [alertMessage, data.latitude, data.longitude]
        );
        alertPush = {
          accountIds: inserted.rows.map(r => String(r.account_id)),
          message: alertMessage,
        };
      }
      return res.rows[0];
    });
    if (alertPush && this.push?.isEnabled()) {
      const pushData: { accountIds: string[]; message: string } = alertPush;
      void this.push.notifyAccounts(pushData.accountIds, {
        title: 'Cảnh báo lũ lụt khẩn cấp',
        body: pushData.message,
        kind: 'flood_alert',
        category: 'floodAlerts',
      });
    }
    return this.formatHazard(row);
  }

  async updateHazard(actor: Actor, id: string, input: unknown) {
    requireAdmin(actor, 'requests:review');
    z.string().uuid().parse(id);
    const data = hazardUpdateSchema.parse(input);
    const existing = (await this.db.pool.query('SELECT * FROM flood_hazards WHERE id=$1', [id])).rows[0];
    if (!existing) throw new ApiError(404, 'HAZARD_NOT_FOUND', 'Không tìm thấy thông tin vùng ngập.');

    const nextActive = data.active ?? existing.active;
    const res = await this.db.pool.query(
      `UPDATE flood_hazards
       SET severity=$2, title=$3, description=$4, radius_metres=$5, active=$6,
           updated_by=$7, updated_at=clock_timestamp(),
           deactivated_at=CASE WHEN $6 = false THEN COALESCE(deactivated_at, clock_timestamp()) ELSE NULL END
       WHERE id=$1 RETURNING *`,
      [
        id,
        data.severity ?? existing.severity,
        data.title ?? existing.title,
        data.description ?? existing.description,
        data.radiusMetres ?? existing.radius_metres,
        nextActive,
        actor.id,
      ]
    );
    return this.formatHazard(res.rows[0]);
  }

  async deactivateHazard(actor: Actor, id: string) {
    return this.updateHazard(actor, id, { active: false });
  }

  listOfflinePacks() {
    const base = this.config.MAP_PACK_BASE_URL.replace(/\/+$/, '');
    return {
      configured: base.length > 0,
      items: vietnamProvinces.map(province => {
        const id = slugifyProvince(province);
        const filename = `${id}.pmtiles`;
        return {
          id,
          province,
          filename,
          downloadUrl: base.length > 0 ? `${base}/${filename}` : null,
        };
      }),
    };
  }
}

