import { randomUUID } from 'node:crypto';
import { Readable } from 'node:stream';
import { hash } from '@node-rs/argon2';
import { PoolClient } from 'pg';
import { z } from 'zod';
import { Actor, ADMIN_PERMISSIONS, AuthService, normalizeEmail, normalizePhone, passwordOptions, requireAdmin, requireRole } from '../auth/auth.service.js';
import { validatePassword } from '../auth/common-passwords.js';
import { AppConfig } from '../common/config.js';
import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';
import { DEFAULT_PAGE_SIZE, normalizePageLimit } from '../common/pagination.js';
import { vietnamProvinces } from '../common/vietnam-regions.js';
import { MAX_TEAM_DOCUMENT_BYTES, ObjectStorage } from '../evidence/storage.js';

export const MAX_TEAM_DOCUMENTS = 20;

function maskIdNumber(value: string): string {
  const trimmed = (value ?? '').trim();
  if (!trimmed) return '';
  if (trimmed.length <= 4) return '*'.repeat(trimmed.length);
  return '*'.repeat(trimmed.length - 4) + trimmed.slice(-4);
}

const teamProfileSchema = z.object({
  teamName: z.string().trim().min(2, 'Tên đội cần ít nhất 2 ký tự.').max(120, 'Tên đội tối đa 120 ký tự.'),
  leaderName: z.string().trim().min(2, 'Tên người phụ trách cần ít nhất 2 ký tự.').max(80, 'Tên người phụ trách tối đa 80 ký tự.'),
  leaderIdNumber: z.string().trim().max(20).refine(
    v => v.length === 0 || /^\d{9}$|^\d{12}$/.test(v),
    'Số CMND/CCCD nếu nhập phải gồm đúng 9 hoặc 12 chữ số.',
  ).default(''),
  contactPhone: z.string().trim().min(1).max(40),
  province: z.enum(vietnamProvinces, { message: 'Tỉnh/Thành phố không thuộc danh mục 34 đơn vị hành chính hợp lệ.' }),
  communes: z.array(z.string().trim().min(1).max(80)).min(1, 'Vui lòng chọn ít nhất một xã/phường hoặc khu vực hoạt động.').max(50).transform(
    list => [...new Set(list.map(v => v.trim()).filter(Boolean))],
  ),
  memberCount: z.coerce.number().int().min(1, 'Số thành viên phải từ 1 trở lên.').max(500),
  vehicles: z.string().trim().max(500).default(''),
  supplies: z.string().trim().max(500).default(''),
  capabilities: z.string().trim().max(500).default(''),
});

const registerTeamSchema = teamProfileSchema.extend({
  phone: z.string().trim().min(1).max(40),
  password: z.string().min(1).max(1024),
}).strict();

const updateTeamSchema = teamProfileSchema.strict();
const updateApprovedTeamSchema = z.object({
  memberCount: z.coerce.number().int().min(1, 'Số thành viên phải từ 1 trở lên.').max(500),
  vehicles: z.string().trim().max(500).default(''),
  supplies: z.string().trim().max(500).default(''),
  capabilities: z.string().trim().max(500).default(''),
}).strict();

export class TeamsService {
  constructor(
    private readonly db: Database,
    private readonly auth: AuthService,
    private readonly storage: ObjectStorage,
    private readonly config: AppConfig,
  ) {}

  private formatTeam(row: any, docs: any[] = [], maskLeaderId = false) {
    return {
      accountId: row.account_id,
      teamName: row.team_name,
      leaderName: row.leader_name,
      leaderIdNumber: maskLeaderId ? maskIdNumber(row.leader_id_number) : row.leader_id_number,
      contactPhone: row.contact_phone,
      province: row.province,
      communes: row.communes ?? [],
      memberCount: row.member_count,
      vehicles: row.vehicles,
      supplies: row.supplies,
      capabilities: row.capabilities,
      status: row.status,
      reviewReason: row.review_reason ?? '',
      reviewedAt: row.reviewed_at ? new Date(row.reviewed_at).toISOString() : null,
      createdAt: new Date(row.created_at).toISOString(),
      updatedAt: new Date(row.updated_at).toISOString(),
      documents: docs.map(d => ({
        id: d.id,
        title: d.title,
        originalName: d.original_name,
        mimeType: d.mime_type,
        byteLength: Number(d.byte_length),
        createdAt: new Date(d.created_at).toISOString(),
      })),
    };
  }

  async registerTeam(input: unknown) {
    if (!(await this.auth.isVerificationConfigured())) {
      await this.auth.startVerification('unconfigured', 'unconfigured');
    }
    const data = registerTeamSchema.parse(input);
    const phone = normalizePhone(data.phone);
    const contactPhone = normalizePhone(data.contactPhone);
    validatePassword(data.password, phone, data.phone);

    const existing = await this.db.pool.query('SELECT id, phone_verified_at FROM accounts WHERE phone=$1', [phone]);
    if (existing.rowCount) {
      if (await this.auth.hasOtpSender()) {
        const otpMeta = await this.auth.issueRegistrationOtp(phone, !existing.rows[0].phone_verified_at);
        return { accepted: true, verification: 'pending', ...otpMeta };
      }
      const verification = await this.auth.startVerification(randomUUID(), phone);
      return { accepted: true, verification };
    }

    const accountId = randomUUID();
    const passwordHash = await hash(data.password, passwordOptions);
    await this.db.transaction(async sql => {
      await sql.query(
        `INSERT INTO accounts(id,phone,display_name,password_hash,role,permissions,team_approved,is_test_account)
         VALUES($1,$2,$3,$4,'rescue','{}',false,$5)`,
        [accountId, phone, data.teamName, passwordHash, this.config.NODE_ENV !== 'production']
      );
      await sql.query(
        `INSERT INTO rescue_teams(account_id,team_name,leader_name,leader_id_number,contact_phone,province,communes,member_count,vehicles,supplies,capabilities,status)
         VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,'pending')`,
        [
          accountId, data.teamName, data.leaderName, data.leaderIdNumber, contactPhone,
          data.province, data.communes, data.memberCount, data.vehicles, data.supplies, data.capabilities,
        ]
      );
      await sql.query(
        `INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$1,'team.submitted','')`,
        [accountId]
      );
    });

    if (await this.auth.hasOtpSender()) {
      const otpMeta = await this.auth.issueRegistrationOtp(phone, true);
      return { accepted: true, verification: 'pending', ...otpMeta };
    }
    const verification = await this.auth.startVerification(accountId, phone);
    return { accepted: true, verification };
  }

  async getMyTeam(actor: Actor) {
    requireRole(actor, 'rescue');
    const team = (await this.db.pool.query('SELECT * FROM rescue_teams WHERE account_id=$1', [actor.id])).rows[0];
    if (!team) {
      return {
        accountId: actor.id,
        teamName: actor.displayName,
        leaderName: actor.displayName,
        leaderIdNumber: '',
        contactPhone: actor.phone ?? '',
        province: vietnamProvinces[0],
        communes: [],
        memberCount: 1,
        vehicles: '',
        supplies: '',
        capabilities: '',
        status: actor.teamApproved ? 'approved' : 'pending',
        reviewReason: '',
        reviewedAt: null,
        createdAt: new Date().toISOString(),
        updatedAt: new Date().toISOString(),
        documents: [],
      };
    }
    const docs = (await this.db.pool.query('SELECT * FROM team_documents WHERE team_id=$1 ORDER BY created_at ASC', [actor.id])).rows;
    return this.formatTeam(team, docs);
  }

  private async releaseActiveAssignments(sql: PoolClient, actor: Actor, teamId: string) {
    const active = await sql.query(
      `SELECT id, request_id
       FROM assignments
       WHERE rescuer_id = $1 AND ended_at IS NULL
       ORDER BY request_id
       FOR UPDATE`,
      [teamId],
    );
    for (const assign of active.rows) {
      await sql.query('UPDATE assignments SET ended_at = clock_timestamp() WHERE id = $1', [assign.id]);
      const updatedReq = await sql.query(
        `UPDATE relief_requests
         SET stage = 'waiting', revision = revision + 1, updated_at = clock_timestamp()
         WHERE id = $1 AND stage = 'accepted'
         RETURNING revision`,
        [assign.request_id],
      );
      if (updatedReq.rowCount) {
        const revision = updatedReq.rows[0].revision;
        await sql.query(
          `INSERT INTO request_history(request_id, actor_id, action, revision, details)
           VALUES ($1, $2, 'dispatch.returned', $3, $4::jsonb)`,
          [
            assign.request_id,
            actor.id,
            revision,
            JSON.stringify({
              teamId,
              reason: 'Đội cứu hộ bị tạm đình chỉ hoặc khóa tài khoản',
              autoReleased: true,
            }),
          ],
        );
      }
    }
  }

  async updateMyTeam(actor: Actor, input: unknown) {
    requireRole(actor, 'rescue');
    const updated = await this.db.transaction(async sql => {
      const current = (await sql.query('SELECT * FROM rescue_teams WHERE account_id=$1 FOR UPDATE', [actor.id])).rows[0];
      if (current?.status === 'suspended') {
        throw new ApiError(403, 'TEAM_SUSPENDED', 'Đội đang bị tạm đình chỉ. Không thể tự chỉnh sửa hồ sơ.');
      }
      const isApproved = current ? current.status === 'approved' : actor.teamApproved;
      if (isApproved) {
        const partial = updateApprovedTeamSchema.safeParse(input);
        let resources: z.infer<typeof updateApprovedTeamSchema>;
        if (partial.success) {
          resources = partial.data;
        } else {
          const full = teamProfileSchema.extend({
            communes: z.array(z.string().trim().min(1).max(80)).max(50).default([]),
          }).strict().parse(input);
          const contactPhone = normalizePhone(full.contactPhone);
          if (current) {
            const currentCommunes = Array.isArray(current.communes) ? current.communes : [];
            const lockedChanged =
              full.teamName !== current.team_name ||
              full.leaderName !== current.leader_name ||
              full.leaderIdNumber !== current.leader_id_number ||
              contactPhone !== current.contact_phone ||
              full.province !== current.province ||
              JSON.stringify(full.communes) !== JSON.stringify(currentCommunes);
            if (lockedChanged) {
              throw new ApiError(
                403,
                'TEAM_PROFILE_LOCKED',
                'Hồ sơ đội đã được phê duyệt chỉ được cập nhật số thành viên, phương tiện, vật tư và năng lực chuyên môn.',
              );
            }
          }
          resources = {
            memberCount: full.memberCount,
            vehicles: full.vehicles,
            supplies: full.supplies,
            capabilities: full.capabilities,
          };
        }

        if (!current) {
          const inserted = await sql.query(
            `INSERT INTO rescue_teams(account_id,team_name,leader_name,leader_id_number,contact_phone,province,communes,member_count,vehicles,supplies,capabilities,status)
             VALUES($1,$2,$3,'',$4,$5,$6,$7,$8,$9,$10,'approved') RETURNING *`,
            [
              actor.id,
              actor.displayName || 'Đội cứu hộ',
              actor.displayName || 'Đội trưởng',
              actor.phone ?? '',
              vietnamProvinces[0],
              [],
              resources.memberCount,
              resources.vehicles,
              resources.supplies,
              resources.capabilities,
            ],
          );
          await sql.query(`INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$1,'team.updated','')`, [actor.id]);
          return inserted.rows[0];
        }

        const res = await sql.query(
          `UPDATE rescue_teams SET member_count=$2, vehicles=$3, supplies=$4, capabilities=$5, updated_at=clock_timestamp()
           WHERE account_id=$1 RETURNING *`,
          [actor.id, resources.memberCount, resources.vehicles, resources.supplies, resources.capabilities],
        );
        await sql.query(`INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$1,'team.updated','')`, [actor.id]);
        return res.rows[0];
      }

      const data = updateTeamSchema.parse(input);
      const contactPhone = normalizePhone(data.contactPhone);
      if (!current) {
        const inserted = await sql.query(
          `INSERT INTO rescue_teams(account_id,team_name,leader_name,leader_id_number,contact_phone,province,communes,member_count,vehicles,supplies,capabilities,status)
           VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,'pending') RETURNING *`,
          [
            actor.id, data.teamName, data.leaderName, data.leaderIdNumber, contactPhone,
            data.province, data.communes, data.memberCount, data.vehicles, data.supplies, data.capabilities,
          ]
        );
        await sql.query('UPDATE accounts SET display_name=$1 WHERE id=$2', [data.teamName, actor.id]);
        await sql.query(`INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$1,'team.updated','')`, [actor.id]);
        return inserted.rows[0];
      }
      const nextStatus = current.status === 'rejected' ? 'pending' : current.status;
      const nextReason = current.status === 'rejected' ? '' : current.review_reason;
      const res = await sql.query(
        `UPDATE rescue_teams SET team_name=$2, leader_name=$3, leader_id_number=$4, contact_phone=$5,
         province=$6, communes=$7, member_count=$8, vehicles=$9, supplies=$10, capabilities=$11,
         status=$12, review_reason=$13, updated_at=clock_timestamp()
         WHERE account_id=$1 RETURNING *`,
        [
          actor.id, data.teamName, data.leaderName, data.leaderIdNumber, contactPhone,
          data.province, data.communes, data.memberCount, data.vehicles, data.supplies, data.capabilities,
          nextStatus, nextReason,
        ]
      );
      await sql.query('UPDATE accounts SET display_name=$1 WHERE id=$2', [data.teamName, actor.id]);
      await sql.query(`INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$1,'team.updated','')`, [actor.id]);
      return res.rows[0];
    });
    const docs = (await this.db.pool.query('SELECT * FROM team_documents WHERE team_id=$1 ORDER BY created_at ASC', [actor.id])).rows;
    return this.formatTeam(updated, docs);
  }

  async uploadDocument(actor: Actor, title: string, originalName: string, stream: Readable) {
    requireRole(actor, 'rescue');
    if (!this.storage.putDocumentStream) {
      throw new ApiError(500, 'STORAGE_NOT_SUPPORTED', 'Bộ lưu trữ chưa hỗ trợ tải tài liệu.');
    }
    const cleanTitle = z.string().trim().min(2, 'Tên giấy tờ cần ít nhất 2 ký tự.').max(120).parse(title);
    const cleanName = z.string().trim().min(1).max(160).parse(originalName || 'document');

    const team = (await this.db.pool.query('SELECT status FROM rescue_teams WHERE account_id=$1', [actor.id])).rows[0];
    if (!team) {
      throw new ApiError(404, 'TEAM_NOT_FOUND', 'Hãy lưu thông tin hồ sơ đội trước khi tải tài liệu.');
    }
    if (team.status === 'suspended') {
      throw new ApiError(403, 'TEAM_SUSPENDED', 'Đội đang bị tạm đình chỉ.');
    }
    if (team.status === 'approved') {
      throw new ApiError(403, 'TEAM_APPROVED_DOCUMENTS_LOCKED', 'Hồ sơ đội đã được phê duyệt, không thể tải thêm giấy tờ xác minh.');
    }
    const countRow = (await this.db.pool.query('SELECT count(*)::int n FROM team_documents WHERE team_id=$1', [actor.id])).rows[0];
    if (countRow.n >= MAX_TEAM_DOCUMENTS) {
      throw new ApiError(422, 'TOO_MANY_DOCUMENTS', `Mỗi hồ sơ chỉ được tải lên tối đa ${MAX_TEAM_DOCUMENTS} tệp minh chứng.`);
    }

    const docId = randomUUID();
    const uploaded = await this.storage.putDocumentStream(docId, stream, MAX_TEAM_DOCUMENT_BYTES);
    try {
      const inserted = await this.db.transaction(async sql => {
        const locked = (await sql.query('SELECT count(*)::int n FROM team_documents WHERE team_id=$1', [actor.id])).rows[0];
        if (locked.n >= MAX_TEAM_DOCUMENTS) {
          throw new ApiError(422, 'TOO_MANY_DOCUMENTS', `Mỗi hồ sơ chỉ được tải lên tối đa ${MAX_TEAM_DOCUMENTS} tệp minh chứng.`);
        }
        return (await sql.query(
          `INSERT INTO team_documents(id,team_id,title,original_name,mime_type,storage_key,sha256,byte_length)
           VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING *`,
          [docId, actor.id, cleanTitle, cleanName, uploaded.mimeType, uploaded.storageKey, uploaded.sha256, uploaded.byteLength]
        )).rows[0];
      });
      return {
        id: inserted.id,
        title: inserted.title,
        originalName: inserted.original_name,
        mimeType: inserted.mime_type,
        byteLength: Number(inserted.byte_length),
        createdAt: new Date(inserted.created_at).toISOString(),
      };
    } catch (error) {
      await this.storage.deleteDocument?.(uploaded.storageKey);
      throw error;
    }
  }

  async deleteDocument(actor: Actor, docId: string) {
    requireRole(actor, 'rescue');
    z.string().uuid().parse(docId);
    const storageKey = await this.db.transaction(async sql => {
      const team = (await sql.query('SELECT status FROM rescue_teams WHERE account_id=$1 FOR UPDATE', [actor.id])).rows[0];
      if (team?.status === 'suspended') {
        throw new ApiError(403, 'TEAM_SUSPENDED', 'Đội đang bị tạm đình chỉ.');
      }
      if (team?.status === 'approved') {
        throw new ApiError(
          403,
          'TEAM_APPROVED_DOCUMENTS_LOCKED',
          'Hồ sơ đội đã được phê duyệt, không thể xóa tài liệu xác minh.',
        );
      }
      const deleted = await sql.query(
        'DELETE FROM team_documents WHERE id=$1 AND team_id=$2 RETURNING storage_key',
        [docId, actor.id]
      );
      if (!deleted.rowCount) throw new ApiError(404, 'DOCUMENT_NOT_FOUND', 'Không tìm thấy tệp minh chứng.');
      return deleted.rows[0].storage_key as string;
    });
    await this.storage.deleteDocument?.(storageKey);
    return { deleted: true };
  }

  async readDocument(actor: Actor, docId: string) {
    z.string().uuid().parse(docId);
    if (actor.role === 'admin') {
      requireAdmin(actor, 'requests:read');
    } else if (actor.role !== 'rescue') {
      throw new ApiError(403, 'FORBIDDEN', 'Bạn không có quyền xem tệp minh chứng đội.');
    }
    const row = (await this.db.pool.query('SELECT * FROM team_documents WHERE id=$1', [docId])).rows[0];
    if (!row || (actor.role === 'rescue' && row.team_id !== actor.id)) {
      throw new ApiError(404, 'DOCUMENT_NOT_FOUND', 'Không tìm thấy tệp minh chứng.');
    }
    if (!this.storage.getDocumentBytes) {
      throw new ApiError(500, 'STORAGE_NOT_SUPPORTED', 'Bộ lưu trữ chưa hỗ trợ đọc tài liệu.');
    }
    const bytes = await this.storage.getDocumentBytes(row.storage_key);
    return {
      mimeType: row.mime_type as string,
      originalName: row.original_name as string,
      bytes,
    };
  }

  async listTeams(
    actor: Actor,
    status?: string,
    opts?: { search?: string; province?: string; before?: string; limit?: unknown }
  ) {
    requireAdmin(actor, 'requests:read');
    const filter = status ? z.enum(['pending', 'approved', 'rejected', 'suspended']).parse(status) : null;
    const cleanSearch = opts?.search?.trim() || null;
    const cleanProvince = opts?.province?.trim() || null;
    const cursor = opts?.before?.trim() ? z.string().uuid().parse(opts.before.trim()) : null;
    const pageSize = normalizePageLimit(opts?.limit, DEFAULT_PAGE_SIZE, 50);

    const [countRes, result] = await Promise.all([
      cursor === null
        ? this.db.pool.query(
            `SELECT COUNT(*)::int AS total
             FROM rescue_teams t
             JOIN accounts a ON a.id = t.account_id
             WHERE ($1::text IS NULL OR t.status = $1)
               AND ($2::text IS NULL OR t.province = $2)
               AND ($3::text IS NULL OR strpos(lower(t.team_name), lower($3)) > 0
                    OR strpos(lower(t.leader_name), lower($3)) > 0
                    OR strpos(t.contact_phone, $3) > 0)`,
            [filter, cleanProvince, cleanSearch]
          )
        : Promise.resolve(null),
      this.db.pool.query(
        `WITH cur AS (
           SELECT
             CASE status WHEN 'pending' THEN 0 WHEN 'rejected' THEN 1 WHEN 'approved' THEN 2 ELSE 3 END AS r,
             created_at,
             account_id
           FROM rescue_teams
           WHERE account_id = $4::uuid
         )
         SELECT t.*, a.phone_verified_at, a.locked_at,
           (SELECT count(*)::int FROM team_documents d WHERE d.team_id = t.account_id) AS document_count
         FROM rescue_teams t
         JOIN accounts a ON a.id = t.account_id
         WHERE ($1::text IS NULL OR t.status = $1)
           AND ($2::text IS NULL OR t.province = $2)
           AND ($3::text IS NULL OR strpos(lower(t.team_name), lower($3)) > 0
                OR strpos(lower(t.leader_name), lower($3)) > 0
                OR strpos(t.contact_phone, $3) > 0)
           AND ($4::uuid IS NULL OR EXISTS (
             SELECT 1 FROM cur WHERE
               (CASE t.status WHEN 'pending' THEN 0 WHEN 'rejected' THEN 1 WHEN 'approved' THEN 2 ELSE 3 END) > cur.r
               OR (
                 (CASE t.status WHEN 'pending' THEN 0 WHEN 'rejected' THEN 1 WHEN 'approved' THEN 2 ELSE 3 END) = cur.r
                 AND (t.created_at, t.account_id) < (cur.created_at, cur.account_id)
               )
           ))
         ORDER BY CASE t.status WHEN 'pending' THEN 0 WHEN 'rejected' THEN 1 WHEN 'approved' THEN 2 ELSE 3 END ASC,
                  t.created_at DESC,
                  t.account_id DESC
         LIMIT $5`,
        [filter, cleanProvince, cleanSearch, cursor, pageSize + 1]
      ),
    ]);

    const rows = result.rows.slice(0, pageSize);
    return {
      items: rows.map(r => ({
        ...this.formatTeam(r, [], true),
        documentCount: r.document_count,
        phoneVerified: !!r.phone_verified_at,
        locked: !!r.locked_at,
      })),
      nextCursor: result.rows.length > pageSize ? String(rows.at(-1).account_id) : null,
      ...(countRes ? { total: Number(countRes.rows[0]?.total ?? rows.length) } : {}),
    };
  }

  async getTeamDetail(actor: Actor, teamId: string) {
    requireAdmin(actor, 'requests:read');
    z.string().uuid().parse(teamId);
    const row = (await this.db.pool.query('SELECT * FROM rescue_teams WHERE account_id=$1', [teamId])).rows[0];
    if (!row) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Không tìm thấy hồ sơ đội cứu hộ.');
    const docs = (await this.db.pool.query('SELECT * FROM team_documents WHERE team_id=$1 ORDER BY created_at ASC', [teamId])).rows;
    return this.formatTeam(row, docs);
  }

  async reviewTeam(actor: Actor, teamId: string, input: unknown) {
    requireAdmin(actor, 'requests:read');
    requireAdmin(actor, 'teams:manage');
    z.string().uuid().parse(teamId);
    const body = z.object({
      decision: z.enum(['approved', 'rejected', 'suspended']),
      reason: z.string().trim().max(2000).default(''),
    }).strict().parse(input);
    if ((body.decision === 'rejected' || body.decision === 'suspended') && body.reason.length < 3) {
      throw new ApiError(422, 'REASON_REQUIRED', 'Vui lòng nhập lý do từ chối hoặc tạm đình chỉ (ít nhất 3 ký tự).');
    }

    const updated = await this.db.transaction(async sql => {
      const existing = (await sql.query('SELECT * FROM rescue_teams WHERE account_id=$1 FOR UPDATE', [teamId])).rows[0];
      if (!existing) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Không tìm thấy hồ sơ đội cứu hộ.');

      const res = await sql.query(
        `UPDATE rescue_teams SET status=$2, review_reason=$3, reviewed_by=$4, reviewed_at=clock_timestamp(), updated_at=clock_timestamp()
         WHERE account_id=$1 RETURNING *`,
        [teamId, body.decision, body.reason, actor.id]
      );
      await sql.query('UPDATE accounts SET team_approved=$2 WHERE id=$1', [teamId, body.decision === 'approved']);
      if (body.decision === 'suspended') {
        await this.releaseActiveAssignments(sql, actor, teamId);
      }
      await sql.query(
        `INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$2,$3,$4)`,
        [actor.id, teamId, `team.${body.decision}`, body.reason]
      );
      return res.rows[0];
    });
    const docs = (await this.db.pool.query('SELECT * FROM team_documents WHERE team_id=$1 ORDER BY created_at ASC', [teamId])).rows;
    return this.formatTeam(updated, docs);
  }

  async listAccounts(actor: Actor, search?: string, role?: string, before?: string, limit?: unknown) {
    requireAdmin(actor, 'requests:read');
    const cleanRole = role ? z.enum(['citizen', 'rescue', 'admin']).parse(role) : null;
    const cleanSearch = search?.trim() || null;
    const cursor = before?.trim() ? z.string().uuid().parse(before.trim()) : null;
    const pageSize = normalizePageLimit(limit, DEFAULT_PAGE_SIZE, 50);

    const [countRes, result] = await Promise.all([
      cursor === null
        ? this.db.pool.query(
            `SELECT COUNT(*)::int AS total
             FROM accounts
             WHERE deleted_at IS NULL
               AND ($1::text IS NULL OR role=$1)
               AND ($2::text IS NULL OR strpos(lower(display_name), lower($2)) > 0
                    OR strpos(COALESCE(phone, ''), $2) > 0
                    OR strpos(lower(COALESCE(email, '')), lower($2)) > 0)`,
            [cleanRole, cleanSearch]
          )
        : Promise.resolve(null),
      this.db.pool.query(
        `SELECT id, phone, email, display_name, role, permissions, phone_verified_at, locked_at, team_approved, created_at
         FROM accounts
         WHERE deleted_at IS NULL
           AND ($1::text IS NULL OR role=$1)
           AND ($2::text IS NULL OR strpos(lower(display_name), lower($2)) > 0
                OR strpos(COALESCE(phone, ''), $2) > 0
                OR strpos(lower(COALESCE(email, '')), lower($2)) > 0)
           AND ($3::uuid IS NULL OR (created_at, id) < (SELECT created_at, id FROM accounts WHERE id=$3))
         ORDER BY created_at DESC, id DESC
         LIMIT $4`,
        [cleanRole, cleanSearch, cursor, pageSize + 1]
      ),
    ]);

    const rows = result.rows.slice(0, pageSize);
    return {
      items: rows.map(r => ({
        id: r.id,
        phone: r.phone ?? null,
        email: r.email ?? null,
        displayName: r.display_name,
        role: r.role,
        permissions: Array.isArray(r.permissions) ? r.permissions : [],
        verified: !!r.phone_verified_at,
        locked: !!r.locked_at,
        lockedAt: r.locked_at ? new Date(r.locked_at).toISOString() : null,
        teamApproved: !!r.team_approved,
        createdAt: new Date(r.created_at).toISOString(),
      })),
      nextCursor: result.rows.length > pageSize ? String(rows.at(-1).id) : null,
      ...(countRes ? { total: Number(countRes.rows[0]?.total ?? rows.length) } : {}),
    };
  }

  async provisionAccount(actor: Actor, input: unknown) {
    requireAdmin(actor, 'requests:read');
    requireAdmin(actor, 'accounts:manage');

    const body = z.object({
      role: z.enum(['admin', 'rescue', 'citizen']),
      displayName: z.string().trim().min(2, 'Tên hiển thị cần ít nhất 2 ký tự.').max(80, 'Tên hiển thị tối đa 80 ký tự.'),
      phone: z.string().trim().max(40).optional(),
      email: z.string().trim().max(120).optional(),
      password: z.string().min(1).max(1024),
      permissions: z.array(z.enum(ADMIN_PERMISSIONS)).max(ADMIN_PERMISSIONS.length).optional(),
      reason: z.string().trim().max(500).default(''),
      team: z.object({
        teamName: z.string().trim().min(2).max(120).optional(),
        leaderName: z.string().trim().min(2).max(80).optional(),
        leaderIdNumber: z.string().trim().max(20).refine(
          v => v.length === 0 || /^\d{9}$|^\d{12}$/.test(v),
          'Số CMND/CCCD nếu nhập phải gồm đúng 9 hoặc 12 chữ số.',
        ).default(''),
        contactPhone: z.string().trim().max(40).optional(),
        province: z.enum(vietnamProvinces, { message: 'Tỉnh/Thành phố không thuộc danh mục 34 đơn vị hành chính hợp lệ.' }),
        communes: z.array(z.string().trim().min(1).max(80)).min(1).max(50).optional(),
        memberCount: z.coerce.number().int().min(1).max(500).default(1),
        vehicles: z.string().trim().max(500).default(''),
        supplies: z.string().trim().max(500).default(''),
        capabilities: z.string().trim().max(500).default(''),
        approved: z.boolean().default(true),
      }).strict().optional(),
    }).strict().parse(input);

    const rawPhone = body.phone?.trim() || '';
    const rawEmail = body.email?.trim() || '';
    const phone = rawPhone ? normalizePhone(rawPhone) : null;
    const email = rawEmail ? normalizeEmail(rawEmail) : null;

    if (!phone && !email) {
      throw new ApiError(422, 'IDENTIFIER_REQUIRED', 'Vui lòng nhập ít nhất số điện thoại hoặc email.');
    }
    if ((body.role === 'citizen' || body.role === 'rescue') && !phone) {
      throw new ApiError(422, 'PHONE_REQUIRED', 'Tài khoản người dân và đội cứu hộ bắt buộc có số điện thoại.');
    }
    if (body.role !== 'admin' && body.permissions && body.permissions.length > 0) {
      throw new ApiError(422, 'INVALID_PERMISSIONS', 'Chỉ tài khoản quản trị viên mới được gán quyền quản trị.');
    }
    const permissions = body.role === 'admin'
      ? [...new Set(body.permissions ?? [])]
      : [];
    if (body.role === 'admin' && permissions.length === 0) {
      throw new ApiError(422, 'PERMISSIONS_REQUIRED', 'Vui lòng chọn ít nhất một quyền cho tài khoản quản trị.');
    }
    if (body.role === 'rescue' && !body.team) {
      throw new ApiError(422, 'TEAM_INFO_REQUIRED', 'Vui lòng chọn khu vực/tỉnh hoạt động cho tài khoản đội cứu hộ.');
    }
    if (body.role !== 'rescue' && body.team) {
      throw new ApiError(422, 'INVALID_TEAM_INFO', 'Thông tin đội cứu hộ chỉ áp dụng cho vai trò đội cứu hộ.');
    }

    validatePassword(body.password, phone ?? undefined, rawPhone || undefined, email ?? undefined);
    const passwordHash = await hash(body.password, passwordOptions);

    const accountId = randomUUID();
    const teamApproved = body.role === 'rescue' ? (body.team?.approved ?? true) : false;
    const contactPhone = body.team?.contactPhone?.trim()
      ? normalizePhone(body.team.contactPhone)
      : phone;

    const created = await this.db.transaction(async sql => {
      if (phone) {
        const dupPhone = await sql.query('SELECT id FROM accounts WHERE phone=$1 FOR UPDATE', [phone]);
        if (dupPhone.rowCount) {
          throw new ApiError(409, 'ACCOUNT_EXISTS', 'Số điện thoại này đã tồn tại trên hệ thống.');
        }
      }
      if (email) {
        const dupEmail = await sql.query(
          'SELECT id FROM accounts WHERE LOWER(email)=$1 AND deleted_at IS NULL FOR UPDATE',
          [email],
        );
        if (dupEmail.rowCount) {
          throw new ApiError(409, 'EMAIL_EXISTS', 'Địa chỉ email này đã tồn tại trên hệ thống.');
        }
      }

      const accRow = (
        await sql.query(
          `INSERT INTO accounts(id, phone, email, display_name, password_hash, role, permissions, phone_verified_at, team_approved, is_test_account)
           VALUES($1, $2, $3, $4, $5, $6, $7, clock_timestamp(), $8, false)
           RETURNING id, phone, email, display_name, role, permissions, phone_verified_at, locked_at, team_approved, created_at`,
          [accountId, phone, email, body.displayName, passwordHash, body.role, permissions, teamApproved],
        )
      ).rows[0];

      let teamStatus: string | null = null;
      if (body.role === 'rescue' && body.team) {
        teamStatus = teamApproved ? 'approved' : 'pending';
        const teamName = body.team.teamName ?? body.displayName;
        const leaderName = body.team.leaderName ?? body.displayName;
        const communes = body.team.communes?.length
          ? [...new Set(body.team.communes.map(v => v.trim()).filter(Boolean))]
          : ['Toàn tỉnh'];
        await sql.query(
          `INSERT INTO rescue_teams(
             account_id, team_name, leader_name, leader_id_number, contact_phone,
             province, communes, member_count, vehicles, supplies, capabilities,
             status, review_reason, reviewed_by, reviewed_at
           )
           VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)`,
          [
            accountId,
            teamName,
            leaderName,
            body.team.leaderIdNumber,
            contactPhone,
            body.team.province,
            communes,
            body.team.memberCount,
            body.team.vehicles,
            body.team.supplies,
            body.team.capabilities,
            teamStatus,
            teamApproved ? 'Được cấp sẵn bởi quản trị viên' : '',
            teamApproved ? actor.id : null,
            teamApproved ? new Date() : null,
          ],
        );
      }

      await sql.query(
        `INSERT INTO admin_audit(actor_id, target_account_id, action, reason)
         VALUES($1, $2, 'account.provisioned', $3)`,
        [actor.id, accountId, body.reason || `Cấp tài khoản ${body.role}`],
      );

      return { accRow, teamStatus };
    });

    const r = created.accRow;
    return {
      id: r.id,
      phone: r.phone ?? null,
      email: r.email ?? null,
      displayName: r.display_name,
      role: r.role,
      permissions: Array.isArray(r.permissions) ? r.permissions : [],
      verified: !!r.phone_verified_at,
      locked: !!r.locked_at,
      teamApproved: !!r.team_approved,
      teamStatus: created.teamStatus,
      createdAt: new Date(r.created_at).toISOString(),
    };
  }

  async setAccountLock(actor: Actor, targetId: string, lock: boolean, input: unknown) {
    requireAdmin(actor, 'requests:read');
    requireAdmin(actor, 'accounts:manage');
    z.string().uuid().parse(targetId);
    if (targetId === actor.id) {
      throw new ApiError(422, 'SELF_LOCK_FORBIDDEN', 'Không thể tự khóa tài khoản của chính mình.');
    }
    const body = z.object({ reason: z.string().trim().max(1000).default('') }).parse(input ?? {});
    if (lock && body.reason.length < 3) {
      throw new ApiError(422, 'REASON_REQUIRED', 'Vui lòng nhập lý do khóa tài khoản (ít nhất 3 ký tự).');
    }
    return this.db.transaction(async sql => {
      const target = (await sql.query('SELECT id, role FROM accounts WHERE id=$1 FOR UPDATE', [targetId])).rows[0];
      if (!target) throw new ApiError(404, 'ACCOUNT_NOT_FOUND', 'Không tìm thấy tài khoản.');
      const updated = (await sql.query(
        `UPDATE accounts SET locked_at = ${lock ? 'clock_timestamp()' : 'NULL'} WHERE id=$1 RETURNING id, locked_at`,
        [targetId]
      )).rows[0];
      if (lock) {
        await sql.query('UPDATE sessions SET revoked_at=clock_timestamp() WHERE account_id=$1 AND revoked_at IS NULL', [targetId]);
        if (target.role === 'rescue') {
          await this.releaseActiveAssignments(sql, actor, targetId);
        }
      }
      await sql.query(
        `INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$2,$3,$4)`,
        [actor.id, targetId, lock ? 'account.locked' : 'account.unlocked', body.reason]
      );
      return { id: updated.id, locked: !!updated.locked_at };
    });
  }

  async updateAccountPermissions(actor: Actor, targetId: string, input: unknown) {
    requireAdmin(actor, 'requests:read');
    requireAdmin(actor, 'accounts:manage');
    z.string().uuid().parse(targetId);
    const body = z.object({
      permissions: z.array(z.enum(ADMIN_PERMISSIONS)).max(ADMIN_PERMISSIONS.length),
      reason: z.string().trim().max(1000).default(''),
    }).strict().parse(input);
    const uniquePermissions = [...new Set(body.permissions)];

    return this.db.transaction(async sql => {
      const target = (await sql.query('SELECT id, role, permissions, locked_at FROM accounts WHERE id=$1 FOR UPDATE', [targetId])).rows[0];
      if (!target) throw new ApiError(404, 'ACCOUNT_NOT_FOUND', 'Không tìm thấy tài khoản.');
      if (target.role !== 'admin') {
        throw new ApiError(422, 'NOT_ADMIN_ACCOUNT', 'Chỉ có thể phân quyền quản trị cho tài khoản quản trị viên.');
      }
      if (targetId === actor.id && !uniquePermissions.includes('accounts:manage')) {
        throw new ApiError(422, 'SELF_DEMOTE_FORBIDDEN', 'Không thể tự thu hồi quyền phân quyền tài khoản của chính mình.');
      }
      const hadManage = Array.isArray(target.permissions) && target.permissions.includes('accounts:manage');
      const willHaveManage = uniquePermissions.includes('accounts:manage');
      if (hadManage && !willHaveManage && !target.locked_at) {
        const activeAdmins = (await sql.query(
          `SELECT COUNT(*)::int AS total FROM accounts
           WHERE role='admin' AND locked_at IS NULL AND 'accounts:manage' = ANY(permissions)`
        )).rows[0]?.total ?? 0;
        if (Number(activeAdmins) <= 1) {
          throw new ApiError(422, 'LAST_ADMIN_PROTECTED', 'Phải giữ lại ít nhất một tài khoản quản trị đang hoạt động có quyền phân quyền.');
        }
      }

      const updated = (await sql.query(
        'UPDATE accounts SET permissions=$2 WHERE id=$1 RETURNING id, permissions',
        [targetId, uniquePermissions]
      )).rows[0];
      await sql.query(
        `INSERT INTO admin_audit(actor_id,target_account_id,action,reason) VALUES($1,$2,$3,$4)`,
        [actor.id, targetId, 'account.permissions_updated', body.reason || uniquePermissions.join(', ')]
      );
      return { id: updated.id, permissions: updated.permissions };
    });
  }

  async listAdminAudit(actor: Actor) {
    requireAdmin(actor, 'requests:read');
    const result = await this.db.pool.query(
      `SELECT l.id, l.action, l.reason, l.created_at, a.display_name AS actor_name, t.display_name AS target_name
       FROM admin_audit l
       JOIN accounts a ON a.id = l.actor_id
       JOIN accounts t ON t.id = l.target_account_id
       ORDER BY l.id DESC LIMIT 50`
    );
    return {
      items: result.rows.map(r => ({
        id: String(r.id),
        action: r.action,
        reason: r.reason,
        actorName: r.actor_name,
        targetName: r.target_name,
        createdAt: new Date(r.created_at).toISOString(),
      })),
    };
  }
}

