import { z } from 'zod';
import { Actor, requireAdmin } from '../auth/auth.service.js';
import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';
import {
  decodeCompositeCursor,
  DEFAULT_PAGE_SIZE,
  encodeCompositeCursor,
  normalizePageLimit,
} from '../common/pagination.js';

function escapeCsvCell(value: unknown): string {
  const raw = value === null || value === undefined ? '' : String(value);
  const safe = /^[=+\-@\t\r]/.test(raw) ? `'${raw}` : raw;
  return `"${safe.replace(/"/g, '""')}"`;
}

function daysToFilter(days?: string): number | null {
  if (!days) return null;
  const parsed = z.coerce.number().int().refine(v => [7, 30, 90, 365].includes(v), {
    message: 'Khoảng thời gian thống kê chỉ nhận 7, 30, 90 hoặc 365 ngày.',
  }).parse(days);
  return parsed;
}

export class AdminAnalyticsService {
  constructor(private readonly db: Database) {}

  async dashboard(actor: Actor) {
    requireAdmin(actor, 'requests:read');

    const [statusRes, urgencyRes, areaRes, teamsRes, urgentListRes] = await Promise.all([
      this.db.pool.query(
        `SELECT
           COUNT(*)::int AS total,
           COUNT(*) FILTER (WHERE r.stage = 'waiting' AND r.verification <> 'invalid')::int AS waiting,
           COUNT(*) FILTER (WHERE r.stage = 'waiting' AND r.verification = 'pending')::int AS pending_verification,
           COUNT(*) FILTER (WHERE r.stage = 'waiting' AND r.verification = 'needs_info')::int AS needs_info,
           COUNT(*) FILTER (WHERE r.is_emergency = true AND r.stage IN ('waiting', 'accepted') AND r.verification <> 'invalid')::int AS emergency_open,
           COUNT(*) FILTER (WHERE r.stage = 'accepted')::int AS active,
           COUNT(*) FILTER (WHERE r.stage = 'accepted' AND a.progress = 'accepted')::int AS accepted_only,
           COUNT(*) FILTER (WHERE r.stage = 'accepted' AND a.progress = 'travelling')::int AS travelling,
           COUNT(*) FILTER (WHERE r.stage = 'accepted' AND a.progress = 'arrived')::int AS arrived,
           COUNT(*) FILTER (WHERE r.stage = 'completed')::int AS completed,
           COUNT(*) FILTER (WHERE r.stage = 'cancelled')::int AS cancelled,
           COUNT(*) FILTER (WHERE r.verification = 'invalid')::int AS invalid
         FROM relief_requests r
         LEFT JOIN assignments a ON a.request_id = r.id AND a.ended_at IS NULL
         WHERE r.primary_request_id IS NULL`,
      ),
      this.db.pool.query(
        `SELECT COALESCE(NULLIF(r.data->>'urgency', ''), 'Khác') AS urgency,
           COUNT(*)::int AS total,
           COUNT(*) FILTER (WHERE r.stage IN ('waiting', 'accepted'))::int AS open_count
         FROM relief_requests r
         WHERE r.primary_request_id IS NULL
           AND r.verification <> 'invalid'
           AND r.stage <> 'cancelled'
         GROUP BY 1
         ORDER BY open_count DESC, total DESC`,
      ),
      this.db.pool.query(
        `SELECT area,
           COUNT(*)::int AS total,
           COUNT(*) FILTER (WHERE stage IN ('waiting', 'accepted'))::int AS open_count,
           COUNT(*) FILTER (WHERE stage = 'completed')::int AS completed_count
         FROM (
           SELECT r.stage,
             CASE
               WHEN COALESCE(r.data->>'address', '') ~ '^Vị trí GPS \\('
                 OR COALESCE(r.data->>'address', '') ~ '^\\s*\\(?\\s*-?\\d+(\\.\\d+)?\\s*,\\s*-?\\d+(\\.\\d+)?\\s*\\)?\\s*$'
                 THEN 'Theo tọa độ GPS'
               ELSE COALESCE(
                 NULLIF(
                   TRIM(
                     split_part(
                       regexp_replace(
                         regexp_replace(COALESCE(r.data->>'address', ''), ',\\s*Việt Nam\\s*$', '', 'i'),
                         ',\\s*\\d{5,6}\\s*$',
                         ''
                       ),
                       ',',
                       GREATEST(
                         1,
                         array_length(
                           string_to_array(
                             regexp_replace(
                               regexp_replace(COALESCE(r.data->>'address', ''), ',\\s*Việt Nam\\s*$', '', 'i'),
                               ',\\s*\\d{5,6}\\s*$',
                               ''
                             ),
                             ','
                           ),
                           1
                         )
                       )
                     )
                   ),
                   ''
                 ),
                 'Chưa rõ khu vực'
               )
             END AS area
           FROM relief_requests r
           WHERE r.primary_request_id IS NULL
             AND r.verification <> 'invalid'
         ) sub
         GROUP BY area
         ORDER BY open_count DESC, total DESC
         LIMIT 12`,
      ),
      this.db.pool.query(
        `SELECT
           COUNT(*) FILTER (WHERE COALESCE(t.status, CASE WHEN a.team_approved THEN 'approved' ELSE 'pending' END) = 'pending')::int AS pending_teams,
           COUNT(*) FILTER (WHERE COALESCE(t.status, CASE WHEN a.team_approved THEN 'approved' ELSE 'pending' END) = 'approved')::int AS approved_teams
         FROM accounts a
         LEFT JOIN rescue_teams t ON t.account_id = a.id
         WHERE a.role = 'rescue'
           AND a.deleted_at IS NULL
           AND a.locked_at IS NULL
           AND a.phone_verified_at IS NOT NULL`,
      ),
      this.db.pool.query(
        `SELECT r.id, r.stage, r.verification, r.data, r.is_emergency, r.legal_basis, r.created_at,
           COALESCE(a.progress, r.stage) AS status,
           t.display_name AS team_name
         FROM relief_requests r
         LEFT JOIN assignments a ON a.request_id = COALESCE(r.primary_request_id, r.id) AND a.ended_at IS NULL
         LEFT JOIN accounts t ON t.id = a.rescuer_id
         WHERE r.primary_request_id IS NULL
           AND r.stage IN ('waiting', 'accepted')
           AND r.verification <> 'invalid'
         ORDER BY
           r.is_emergency DESC,
           CASE r.data->>'urgency' WHEN 'Khẩn cấp' THEN 0 WHEN 'Cao' THEN 1 ELSE 2 END,
           r.created_at ASC
         LIMIT 8`,
      ),
    ]);

    const s = statusRes.rows[0] ?? {};
    const t = teamsRes.rows[0] ?? {};
    return {
      generatedAt: new Date().toISOString(),
      totals: {
        totalRequests: Number(s.total ?? 0),
        waiting: Number(s.waiting ?? 0),
        pendingVerification: Number(s.pending_verification ?? 0),
        needsInfo: Number(s.needs_info ?? 0),
        emergencyOpen: Number(s.emergency_open ?? 0),
        active: Number(s.active ?? 0),
        accepted: Number(s.accepted_only ?? 0),
        travelling: Number(s.travelling ?? 0),
        arrived: Number(s.arrived ?? 0),
        completed: Number(s.completed ?? 0),
        cancelled: Number(s.cancelled ?? 0),
        invalid: Number(s.invalid ?? 0),
        pendingTeams: Number(t.pending_teams ?? 0),
        approvedTeams: Number(t.approved_teams ?? 0),
      },
      byUrgency: urgencyRes.rows.map(r => ({
        urgency: r.urgency,
        total: Number(r.total),
        openCount: Number(r.open_count),
      })),
      byArea: areaRes.rows.map(r => ({
        area: r.area,
        total: Number(r.total),
        openCount: Number(r.open_count),
        completedCount: Number(r.completed_count),
      })),
      priorityQueue: urgentListRes.rows.map(r => ({
        id: r.id,
        status: r.status,
        verification: r.verification,
        urgency: r.data?.urgency ?? 'Trung bình',
        isEmergency: Boolean(r.is_emergency),
        legalBasis: r.legal_basis ?? 'consent',
        people: Number(r.data?.people ?? 1),
        types: Array.isArray(r.data?.types) ? r.data.types : [],
        region: r.data?.address ?? '',
        teamName: r.team_name ?? null,
        createdAt: new Date(r.created_at).toISOString(),
      })),
    };
  }

  async statistics(actor: Actor, input: { days?: string }) {
    requireAdmin(actor, 'requests:read');
    const days = daysToFilter(input.days);

    const [summaryRes, timingRes, typesRes, areasRes] = await Promise.all([
      this.db.pool.query(
        `SELECT
           COUNT(*)::int AS total_requests,
           COUNT(*) FILTER (WHERE r.stage = 'completed')::int AS completed_requests,
           COUNT(*) FILTER (WHERE r.stage IN ('waiting', 'accepted') AND r.verification <> 'invalid')::int AS incomplete_requests,
           COUNT(*) FILTER (WHERE r.stage = 'cancelled')::int AS cancelled_requests,
           COUNT(*) FILTER (WHERE r.verification = 'invalid')::int AS invalid_requests,
           COALESCE(SUM((r.data->>'people')::int) FILTER (WHERE r.verification <> 'invalid' AND r.stage <> 'cancelled'), 0)::bigint AS requested_people,
           COALESCE(SUM(o.people_reached), 0)::bigint AS recorded_people_reached,
           COUNT(o.request_id) FILTER (WHERE o.people_reached IS NOT NULL)::int AS recorded_people_cases,
           COUNT(DISTINCT f.request_id) FILTER (WHERE f.confirmed_received = true)::int AS citizen_confirmed_count
         FROM relief_requests r
         LEFT JOIN rescue_outcomes o ON o.request_id = r.id
         LEFT JOIN request_feedback f ON f.request_id = r.id
         WHERE r.primary_request_id IS NULL
           AND ($1::int IS NULL OR r.created_at >= clock_timestamp() - make_interval(days => $1))`,
        [days],
      ),
      this.db.pool.query(
        `SELECT
           ROUND(AVG(EXTRACT(EPOCH FROM (first_assign.first_at - r.created_at)) / 60.0)::numeric, 1) AS avg_accept_minutes,
           ROUND(AVG(EXTRACT(EPOCH FROM (o.completed_at - r.created_at)) / 60.0)::numeric, 1) AS avg_completion_minutes
         FROM relief_requests r
         LEFT JOIN LATERAL (
           SELECT MIN(a.accepted_at) AS first_at
           FROM assignments a
           WHERE a.request_id = r.id
         ) first_assign ON true
         LEFT JOIN rescue_outcomes o ON o.request_id = r.id
         WHERE r.primary_request_id IS NULL
           AND ($1::int IS NULL OR r.created_at >= clock_timestamp() - make_interval(days => $1))`,
        [days],
      ),
      this.db.pool.query(
        `SELECT elem AS type, COUNT(*)::int AS total
         FROM relief_requests r,
              jsonb_array_elements_text(COALESCE(r.data->'types', '[]'::jsonb)) AS elem
         WHERE r.primary_request_id IS NULL
           AND r.verification <> 'invalid'
           AND ($1::int IS NULL OR r.created_at >= clock_timestamp() - make_interval(days => $1))
         GROUP BY elem
         ORDER BY total DESC, elem ASC`,
        [days],
      ),
      this.db.pool.query(
        `SELECT COALESCE(
           NULLIF(TRIM(split_part(COALESCE(r.data->>'address', ''), ',',
             GREATEST(1, array_length(string_to_array(COALESCE(r.data->>'address', ''), ','), 1)))), ''),
           'Chưa rõ khu vực'
         ) AS area,
         COUNT(*)::int AS total,
         COUNT(*) FILTER (WHERE r.stage = 'completed')::int AS completed,
         COUNT(*) FILTER (WHERE r.stage IN ('waiting', 'accepted') AND r.verification <> 'invalid')::int AS pending
         FROM relief_requests r
         WHERE r.primary_request_id IS NULL
           AND r.verification <> 'invalid'
           AND ($1::int IS NULL OR r.created_at >= clock_timestamp() - make_interval(days => $1))
         GROUP BY 1
         ORDER BY total DESC
         LIMIT 12`,
        [days],
      ),
    ]);

    const s = summaryRes.rows[0] ?? {};
    const t = timingRes.rows[0] ?? {};
    return {
      generatedAt: new Date().toISOString(),
      days,
      totals: {
        totalRequests: Number(s.total_requests ?? 0),
        completed: Number(s.completed_requests ?? 0),
        incomplete: Number(s.incomplete_requests ?? 0),
        cancelled: Number(s.cancelled_requests ?? 0),
        invalid: Number(s.invalid_requests ?? 0),
        requestedPeople: Number(s.requested_people ?? 0),
        recordedPeopleReached: Number(s.recorded_people_reached ?? 0),
        recordedPeopleCases: Number(s.recorded_people_cases ?? 0),
        citizenConfirmedCount: Number(s.citizen_confirmed_count ?? 0),
      },
      timings: {
        avgAcceptMinutes: t.avg_accept_minutes === null || t.avg_accept_minutes === undefined ? null : Number(t.avg_accept_minutes),
        avgCompletionMinutes: t.avg_completion_minutes === null || t.avg_completion_minutes === undefined ? null : Number(t.avg_completion_minutes),
      },
      byType: typesRes.rows.map(r => ({ type: r.type, total: Number(r.total) })),
      byArea: areasRes.rows.map(r => ({
        area: r.area,
        total: Number(r.total),
        completed: Number(r.completed),
        pending: Number(r.pending),
      })),
    };
  }

  async exportReport(
    actor: Actor,
    input: { format?: string; status?: string; days?: string; urgency?: string; emergencyOnly?: string },
  ) {
    requireAdmin(actor, 'requests:read');
    requireAdmin(actor, 'reports:export');

    const format = z.enum(['csv', 'json']).default('csv').parse(input.format ?? 'csv');
    const days = daysToFilter(input.days);
    const statusFilter = input.status
      ? z.enum(['waiting', 'accepted', 'completed', 'cancelled']).parse(input.status)
      : null;
    const urgencyFilter = input.urgency?.trim() || null;
    const emergencyOnlyFilter = input.emergencyOnly === '1' || input.emergencyOnly === 'true';

    const rowsRes = await this.db.pool.query(
      `SELECT r.id, r.stage, r.verification, r.is_emergency, r.legal_basis, r.created_at, r.updated_at,
         r.data->>'urgency' AS urgency,
         COALESCE((r.data->>'people')::int, 1) AS requested_people,
         r.data->'types' AS types,
         r.data->>'address' AS address,
         o.people_reached,
         o.delivered_items,
         o.notes AS outcome_notes,
         o.completed_at,
         t.display_name AS team_name,
         f.confirmed_received,
         f.rating,
         f.comment AS feedback_comment
       FROM relief_requests r
       LEFT JOIN rescue_outcomes o ON o.request_id = r.id
       LEFT JOIN accounts t ON t.id = o.rescuer_id
       LEFT JOIN request_feedback f ON f.request_id = r.id
       WHERE ($1::text IS NULL OR r.stage = $1)
         AND ($2::int IS NULL OR r.created_at >= clock_timestamp() - make_interval(days => $2))
         AND ($3::text IS NULL OR r.data->>'urgency' = $3)
         AND ($4::boolean = false OR r.is_emergency = true)
       ORDER BY r.is_emergency DESC, r.created_at DESC
       LIMIT 2000`,
      [statusFilter, days, urgencyFilter, emergencyOnlyFilter],
    );

    await this.db.pool.query(
      `INSERT INTO admin_audit(actor_id, target_account_id, action, reason)
       VALUES ($1, $1, 'report.exported', $2)`,
      [actor.id, `Định dạng ${format.toUpperCase()}, ${rowsRes.rowCount ?? 0} dòng`],
    );

    const items = rowsRes.rows.map(r => ({
      id: r.id,
      stage: r.stage,
      verification: r.verification,
      urgency: r.urgency ?? '',
      isEmergency: Boolean(r.is_emergency),
      legalBasis: r.legal_basis ?? 'consent',
      requestedPeople: Number(r.requested_people ?? 0),
      types: Array.isArray(r.types) ? r.types : [],
      address: r.address ?? '',
      teamName: r.team_name ?? '',
      peopleReached: r.people_reached === null || r.people_reached === undefined ? null : Number(r.people_reached),
      deliveredItems: r.delivered_items ?? [],
      outcomeNotes: r.outcome_notes ?? '',
      completedAt: r.completed_at ? new Date(r.completed_at).toISOString() : '',
      confirmedReceived: r.confirmed_received ?? null,
      rating: r.rating ?? null,
      feedbackComment: r.feedback_comment ?? '',
      createdAt: new Date(r.created_at).toISOString(),
    }));

    if (format === 'json') {
      return {
        format: 'json' as const,
        filename: `bao-cao-cuu-tro-${new Date().toISOString().slice(0, 10)}.json`,
        contentType: 'application/json; charset=utf-8',
        count: items.length,
        data: { generatedAt: new Date().toISOString(), count: items.length, items },
      };
    }

    const headers = [
      'Mã yêu cầu',
      'Trạng thái',
      'Xác minh',
      'Mức khẩn cấp',
      'Khẩn cấp SOS',
      'Căn cứ pháp lý',
      'Số người cần hỗ trợ',
      'Loại cứu trợ',
      'Khu vực',
      'Đội hoàn thành',
      'Số người tiếp cận thực tế',
      'Hàng đã giao',
      'Ghi chú kết quả',
      'Thời gian hoàn thành',
      'Người dân xác nhận',
      'Đánh giá',
      'Phản hồi',
      'Thời điểm tạo',
    ];
    const lines = [headers.map(escapeCsvCell).join(',')];
    for (const item of items) {
      const deliveredText = Array.isArray(item.deliveredItems)
        ? item.deliveredItems.map((d: any) => `${d.type ?? ''}: ${d.quantity ?? ''} ${d.unit ?? ''}`.trim()).join('; ')
        : '';
      lines.push([
        item.id,
        item.stage,
        item.verification,
        item.urgency,
        item.isEmergency ? 'Có' : 'Không',
        item.legalBasis,
        item.requestedPeople,
        item.types.join('; '),
        item.address,
        item.teamName,
        item.peopleReached ?? '',
        deliveredText,
        item.outcomeNotes,
        item.completedAt,
        item.confirmedReceived === null ? '' : item.confirmedReceived ? 'Đã nhận' : 'Chưa xác nhận',
        item.rating ?? '',
        item.feedbackComment,
        item.createdAt,
      ].map(escapeCsvCell).join(','));
    }

    return {
      format: 'csv' as const,
      filename: `bao-cao-cuu-tro-${new Date().toISOString().slice(0, 10)}.csv`,
      contentType: 'text/csv; charset=utf-8',
      count: items.length,
      body: '\uFEFF' + lines.join('\r\n'),
    };
  }

  async unifiedAudit(actor: Actor, input: { action?: string; limit?: string; before?: string }) {
    requireAdmin(actor, 'requests:read');
    requireAdmin(actor, 'audit:read');
    const cleanAction = input.action?.trim() || null;
    const limit = normalizePageLimit(input.limit, DEFAULT_PAGE_SIZE, 100);
    const cursor = decodeCompositeCursor(input.before);

    const res = await this.db.pool.query(
      `SELECT *, to_char(combined.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS cursor_ts FROM (
         SELECT
           'admin-' || l.id::text AS id,
           'admin' AS source,
           l.action,
           l.reason,
           NULL::uuid AS request_id,
           a.display_name AS actor_name,
           t.display_name AS target_name,
           l.created_at
         FROM admin_audit l
         JOIN accounts a ON a.id = l.actor_id
         JOIN accounts t ON t.id = l.target_account_id
         UNION ALL
         SELECT
           'req-' || h.id::text AS id,
           'dispatch' AS source,
           h.action,
           COALESCE(h.details->>'reason', h.details->>'decision', h.details->>'teamName', '') AS reason,
           h.request_id,
           a.display_name AS actor_name,
           COALESCE(r.data->>'address', h.request_id::text) AS target_name,
           h.created_at
         FROM request_history h
         JOIN accounts a ON a.id = h.actor_id
         JOIN relief_requests r ON r.id = h.request_id
         WHERE h.action LIKE 'dispatch.%' OR h.action IN ('reviewed', 'cancelled', 'request.feedback')
       ) combined
       WHERE ($1::text IS NULL OR strpos(lower(combined.action), lower($1)) > 0)
         AND ($3::timestamptz IS NULL OR (combined.created_at, combined.id) < ($3::timestamptz, $4::text))
       ORDER BY combined.created_at DESC, combined.id DESC
       LIMIT $2`,
      [cleanAction, limit + 1, cursor?.ts ?? null, cursor?.id ?? null],
    );

    const rows = res.rows.slice(0, limit);
    const last = rows.at(-1);
    return {
      items: rows.map(r => ({
        id: r.id,
        source: r.source,
        action: r.action,
        reason: r.reason ?? '',
        requestId: r.request_id ?? null,
        actorName: r.actor_name,
        targetName: r.target_name,
        createdAt: new Date(r.created_at).toISOString(),
      })),
      nextCursor: res.rows.length > limit && last
        ? encodeCompositeCursor(last.cursor_ts ?? last.created_at, String(last.id))
        : null,
    };
  }
}
