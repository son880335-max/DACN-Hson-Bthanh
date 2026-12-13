import { randomUUID } from 'node:crypto';
import { Body, Controller, Get, Headers, Param, Post, Query } from '@nestjs/common';
import { z } from 'zod';
import { Actor, AuthService, requireAdmin, requireRole } from '../auth/auth.service.js';
import { recordAccessAudit } from '../common/audit.js';
import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';
import { Operations } from '../common/operations.js';
import { DEFAULT_PAGE_SIZE } from '../common/pagination.js';
import { PushService } from '../common/push.service.js';
import { BoundedRateMap } from '../common/rate-limit-map.js';
import { provinceShortName, vietnamProvinceBounds, vietnamProvinces } from '../common/vietnam-regions.js';
import { getRescueOfflineBundle, reportOfflineConflict } from './offline-conflicts.js';

const id = z.uuid();
const reason = z.string().trim().min(1).max(2000);
const deliveredItemSchema = z.object({
  type: z.string().trim().min(1).max(60),
  quantity: z.number().positive('Số lượng hàng cứu trợ phải lớn hơn 0.').max(100000),
  unit: z.string().trim().min(1).max(30).default('phần'),
}).strict();
const command = z.discriminatedUnion('action', [
  z.object({action:z.literal('claim')}),
  z.object({action:z.literal('return'),reason}),
  z.object({action:z.literal('progress'),progress:z.enum(['travelling','arrived'])}),
  z.object({
    action:z.literal('complete'),
    peopleReached:z.number().int().min(0).max(5000).optional(),
    deliveredItems:z.array(deliveredItemSchema).max(20).refine(
      items => new Set(items.map(i => i.type.trim().toLocaleLowerCase('vi'))).size === items.length,
      'Danh sách hàng cứu trợ không được trùng loại.',
    ).optional(),
    evidenceIds:z.array(id).max(3).optional(),
    notes:z.string().trim().max(2000).optional(),
  }).strict(),
  z.object({action:z.literal('assign'),teamId:id,reason}),
  z.object({action:z.literal('link'),primaryId:id,reason}),
]);
const mutation = z.object({operationId:id,revision:z.number().int().positive(),command});
const modes = z.enum(['mine','waiting','assigned','history','admin']);
const allowedKm = [1, 3, 5, 10, 20, 50] as const;
const query = z.object({
  mode:modes,before:id.optional(),search:z.string().trim().max(160).optional(),
  limit:z.coerce.number().int().min(1).max(DEFAULT_PAGE_SIZE).optional(),
  status:z.enum(['waiting','accepted','travelling','arrived','completed','cancelled','invalid']).optional(),
  type:z.string().trim().min(1).max(60).optional(),urgency:z.string().trim().min(1).max(40).optional(),
  province:z.preprocess(v => (typeof v === 'string' && v.trim() === '' ? undefined : v), z.enum(vietnamProvinces).optional()),
  lat:z.coerce.number().min(-90).max(90).optional(),lon:z.coerce.number().min(-180).max(180).optional(),
  km:z.coerce.number().refine((val): val is typeof allowedKm[number] => (allowedKm as readonly number[]).includes(val), {
    message: 'Khoảng cách km chỉ nhận một trong các giá trị: 1, 3, 5, 10, 20, 50.',
  }).optional(),
}).refine(v=>v.km===undefined || (v.lat!==undefined && v.lon!==undefined));

const projection = `
 SELECT r.id,r.owner_id,r.revision,r.stage,r.verification,r.primary_request_id,r.data,
   r.is_emergency,r.legal_basis,
   r.updated_at,r.created_at,r.latitude,r.longitude,owner.display_name owner_name,owner.phone,
   a.rescuer_id,coalesce(t.display_name, ot.display_name) team_name,
   ro.completed_at outcome_completed_at, ro.people_reached outcome_people_reached,
   CASE WHEN coalesce(p.stage,r.stage)='accepted' THEN coalesce(a.progress,'accepted')
        WHEN coalesce(p.stage,r.stage)='waiting' AND coalesce(p.verification,r.verification)='invalid' THEN 'invalid'
        ELSE coalesce(p.stage,r.stage) END status
 FROM relief_requests r JOIN accounts owner ON owner.id=r.owner_id
 LEFT JOIN relief_requests p ON p.id=r.primary_request_id
 LEFT JOIN assignments a ON a.request_id=coalesce(p.id,r.id) AND a.ended_at IS NULL
 LEFT JOIN accounts t ON t.id=a.rescuer_id
 LEFT JOIN rescue_outcomes ro ON ro.request_id=coalesce(p.id,r.id)
 LEFT JOIN accounts ot ON ot.id=ro.rescuer_id`;

export function dispatchController(db: Database, auth: AuthService, operations: Operations, push?: PushService) {
  const locationQueryLimits = new BoundedRateMap();
  @Controller('api/v1/dispatch')
  class DispatchController {
    @Get()
    async list(@Headers('authorization') token:string,@Query() input:unknown) {
      const actor=await auth.authenticate(token), f=query.parse(input);
      if(f.mode==='mine') requireRole(actor,'citizen');
      else if(f.mode==='admin') requireAdmin(actor,'requests:read');
      else requireRole(actor,'rescue');

      if (f.lat !== undefined && f.lon !== undefined) {
        const now = Date.now();
        locationQueryLimits.prune(now);
        const entry = locationQueryLimits.get(actor.id) ?? { count: 0, resetAt: now + 60_000 };
        if (entry.count >= 30 && entry.resetAt > now) {
          const retryAfter = Math.max(1, Math.ceil((entry.resetAt - now) / 1000));
          throw new ApiError(429, 'RATE_LIMITED', 'Quá giới hạn 30 lần truy vấn vị trí mỗi phút. Vui lòng thử lại sau.', {
            'Retry-After': retryAfter,
          });
        }
        entry.count++;
        locationQueryLimits.set(actor.id, entry, now);
      }

      const reqLat = f.mode === 'waiting' ? 'round(r.latitude::numeric, 2)::double precision' : 'r.latitude';
      const reqLon = f.mode === 'waiting' ? 'round(r.longitude::numeric, 2)::double precision' : 'r.longitude';
      const distance = `6371*2*asin(sqrt(least(1.0,power(sin(radians(${reqLat}-$6::double precision)/2),2)
         +cos(radians($6::double precision))*cos(radians(${reqLat}))*power(sin(radians(${reqLon}-$7::double precision)/2),2))))`;
      const visLat = f.mode === 'waiting' ? 'round(visible.latitude::numeric, 2)::double precision' : 'visible.latitude';
      const visLon = f.mode === 'waiting' ? 'round(visible.longitude::numeric, 2)::double precision' : 'visible.longitude';
      const distSelect = `6371*2*asin(sqrt(least(1.0,power(sin(radians(${visLat}-$6::double precision)/2),2)
         +cos(radians($6::double precision))*cos(radians(${visLat}))*power(sin(radians(${visLon}-$7::double precision)/2),2))))`;

      const provBounds = f.province ? vietnamProvinceBounds[f.province] : null;
      const provShort = f.province ? provinceShortName(f.province) : null;
      const hasRadiusBox = f.lat !== undefined && f.lon !== undefined && f.km !== undefined;
      const latDelta = hasRadiusBox ? f.km! / 111.0 + 0.02 : null;
      const lonDelta = hasRadiusBox
        ? f.km! / (111.0 * Math.max(0.1, Math.cos((f.lat! * Math.PI) / 180))) + 0.02
        : null;
      const minBoxLat = hasRadiusBox ? Math.max(-90, f.lat! - latDelta!) : null;
      const maxBoxLat = hasRadiusBox ? Math.min(90, f.lat! + latDelta!) : null;
      const minBoxLon = hasRadiusBox ? Math.max(-180, f.lon! - lonDelta!) : null;
      const maxBoxLon = hasRadiusBox ? Math.min(180, f.lon! + lonDelta!) : null;
      const pageSize = f.limit ?? DEFAULT_PAGE_SIZE;
      const result=await db.pool.query(`
        WITH visible AS (${projection}, LATERAL (SELECT ${distance} AS km) d
         WHERE ($3::uuid IS NULL OR EXISTS (
           SELECT 1 FROM relief_requests c WHERE c.id=$3 AND (
             (CASE WHEN r.is_emergency THEN 0 ELSE 1 END) > (CASE WHEN c.is_emergency THEN 0 ELSE 1 END)
             OR (
               (CASE WHEN r.is_emergency THEN 0 ELSE 1 END) = (CASE WHEN c.is_emergency THEN 0 ELSE 1 END)
               AND (CASE r.data->>'urgency' WHEN 'Khẩn cấp' THEN 0 WHEN 'Cao' THEN 1 ELSE 2 END) > (CASE c.data->>'urgency' WHEN 'Khẩn cấp' THEN 0 WHEN 'Cao' THEN 1 ELSE 2 END)
             )
             OR (
               (CASE WHEN r.is_emergency THEN 0 ELSE 1 END) = (CASE WHEN c.is_emergency THEN 0 ELSE 1 END)
               AND (CASE r.data->>'urgency' WHEN 'Khẩn cấp' THEN 0 WHEN 'Cao' THEN 1 ELSE 2 END) = (CASE c.data->>'urgency' WHEN 'Khẩn cấp' THEN 0 WHEN 'Cao' THEN 1 ELSE 2 END)
               AND (r.created_at,r.id) < (c.created_at,c.id)
             )
           )
         ))
         AND CASE $1::text
          WHEN 'mine' THEN r.owner_id=$2
          WHEN 'waiting' THEN r.stage='waiting' AND (r.verification='valid' OR (r.is_emergency AND r.verification<>'invalid')) AND r.primary_request_id IS NULL AND a.rescuer_id IS NULL
          WHEN 'assigned' THEN r.primary_request_id IS NULL AND a.rescuer_id=$2
          WHEN 'history' THEN r.primary_request_id IS NULL AND r.stage='completed' AND EXISTS (
            SELECT 1 FROM assignments ha WHERE ha.request_id=r.id AND ha.rescuer_id=$2 AND ha.ended_at IS NOT NULL
          )
          ELSE true END
         AND ($4::text IS NULL OR (r.data->'types') ? $4)
         AND ($5::text IS NULL OR r.data->>'urgency'=$5)
         AND ($17::double precision IS NULL OR (
           r.latitude BETWEEN $17::double precision AND $18::double precision
           AND r.longitude BETWEEN $19::double precision AND $20::double precision
         ))
         AND ($8::double precision IS NULL OR d.km <= $8)
         AND ($11::text IS NULL OR (
           (r.latitude BETWEEN $12::double precision AND $13::double precision
            AND r.longitude BETWEEN $14::double precision AND $15::double precision)
           OR strpos(lower(coalesce(r.data->>'address','')), lower($11)) > 0
         )))
        SELECT visible.*,CASE WHEN $6::double precision IS NULL OR $7::double precision IS NULL
          THEN NULL ELSE ${distSelect} END km
        FROM visible WHERE ($9::text IS NULL OR status=$9)
          AND ($10::text IS NULL OR strpos(lower(id::text),lower($10))>0 OR strpos(lower(coalesce(data->>'address','')),lower($10))>0)
        ORDER BY visible.is_emergency DESC,
          CASE visible.data->>'urgency' WHEN 'Khẩn cấp' THEN 0 WHEN 'Cao' THEN 1 ELSE 2 END ASC,
          visible.created_at DESC,
          visible.id DESC
        LIMIT $16`,
        [
          f.mode,actor.id,f.before??null,f.type??null,f.urgency??null,f.lat??null,f.lon??null,f.km??null,f.status??null,f.search||null,
          provShort, provBounds?.minLat ?? null, provBounds?.maxLat ?? null, provBounds?.minLon ?? null, provBounds?.maxLon ?? null,
          pageSize + 1,
          minBoxLat, maxBoxLat, minBoxLon, maxBoxLon,
        ]);
      const rows=result.rows.slice(0,pageSize);
      return {items:rows.map(r=>card(r,f.mode==='waiting',f.mode==='history')),nextCursor:result.rows.length>pageSize?rows.at(-1).id:null};
    }

    @Get('teams')
    async teams(@Headers('authorization') token:string) {
      const actor=await auth.authenticate(token);
      requireAdmin(actor,'requests:read');
      requireAdmin(actor,'requests:review');
      const result=await db.pool.query(`SELECT id,display_name AS name FROM accounts WHERE role='rescue'
        AND team_approved AND locked_at IS NULL AND phone_verified_at IS NOT NULL ORDER BY display_name,id`);
      return {items:result.rows};
    }

    @Get('offline-bundle')
    async offlineBundle(@Headers('authorization') token: string, @Query('province') province?: string) {
      const actor = await auth.authenticate(token);
      return getRescueOfflineBundle(db, actor, province);
    }

    @Post('offline-conflicts')
    async offlineConflict(@Headers('authorization') token: string, @Body() body: unknown) {
      const actor = await auth.authenticate(token);
      return reportOfflineConflict(db, actor, body);
    }

    @Get(':id')
    async detail(@Headers('authorization') token:string,@Param('id') raw:string) {
      const actor=await auth.authenticate(token), requestId=id.parse(raw);
      if(actor.role==='admin') requireAdmin(actor,'requests:read');
      // Authorize and read sensitive fields from the same database snapshot.
      const result=await db.pool.query(`SELECT v.*,
        (SELECT coalesce(jsonb_agg(h ORDER BY h.id::bigint DESC),'[]') FROM (
          SELECT id::text,action,created_at AS at,
            CASE WHEN $3='admin' THEN details ELSE '{}'::jsonb END AS details
          FROM request_history WHERE (request_id=v.id OR request_id=v.primary_request_id)
          AND action LIKE 'dispatch.%' ORDER BY request_history.id DESC LIMIT 50
        ) h) AS events,
        (SELECT row_to_json(o) FROM (
          SELECT people_reached AS "peopleReached", delivered_items AS "deliveredItems",
            notes, completed_at AS "completedAt"
          FROM rescue_outcomes WHERE request_id = coalesce(v.primary_request_id, v.id)
        ) o) AS outcome,
        (SELECT row_to_json(f) FROM (
          SELECT confirmed_received AS "confirmedReceived", rating, comment,
            created_at AS "createdAt", updated_at AS "updatedAt"
          FROM request_feedback WHERE request_id = coalesce(v.primary_request_id, v.id)
        ) f) AS feedback,
        (SELECT coalesce(jsonb_agg(e ORDER BY e."receivedAt", e.id), '[]') FROM (
          SELECT id, captured_at AS "capturedAt", latitude, longitude, received_at AS "receivedAt"
          FROM evidence WHERE request_id = coalesce(v.primary_request_id, v.id) AND kind='completion'
        ) e) AS completion_evidence
        FROM (${projection} WHERE r.id=$1 AND (
          ($3='citizen' AND r.owner_id=$2) OR $3='admin' OR
          ($3='rescue' AND r.primary_request_id IS NULL AND (
            a.rescuer_id=$2 OR (r.stage='completed' AND EXISTS (
              SELECT 1 FROM assignments ha WHERE ha.request_id=r.id AND ha.rescuer_id=$2 AND ha.ended_at IS NOT NULL
            ))
          )))) v`,
        [requestId,actor.id,actor.role]);
      const row=result.rows[0];
      if(!row) throw new ApiError(404,'REQUEST_NOT_FOUND','Không tìm thấy yêu cầu trong phạm vi truy cập.');
      await recordAccessAudit(db, actor, requestId, row.owner_id, 'dispatch_detail_view');
      const isHistoricalRescue = actor.role === 'rescue' && row.rescuer_id !== actor.id;
      return {
        ...card(row,false,isHistoricalRescue),
        data: isHistoricalRescue ? { ...row.data, address: '[Đã ẩn sau khi hoàn thành]' } : row.data,
        contact: isHistoricalRescue
          ? { name: row.owner_name, phone: '[Đã ẩn theo quy định bảo vệ thông tin]' }
          : { name: row.owner_name, phone: row.phone },
        location: isHistoricalRescue
          ? { latitude: Number(Number(row.latitude).toFixed(2)), longitude: Number(Number(row.longitude).toFixed(2)) }
          : { latitude: row.latitude, longitude: row.longitude },
        outcome: row.outcome ?? null,
        feedback: row.feedback ?? null,
        completionEvidence: row.completion_evidence ?? [],
        events: row.events,
      };
    }

    @Post(':id/actions')
    async act(@Headers('authorization') token:string,@Param('id') raw:string,@Body() input:unknown) {
      const actor=await auth.authenticate(token), requestId=id.parse(raw), payload=mutation.parse(input);
      const cmd=payload.command;
      if(cmd.action==='assign'||cmd.action==='link') {
        requireAdmin(actor,'requests:read');
        requireAdmin(actor,'requests:review');
      } else requireRole(actor,'rescue');
      if(cmd.action==='link' && cmd.primaryId===requestId) throw new ApiError(422,'SELF_LINK','Chọn một yêu cầu chính khác.');
      const pendingPushes: Array<{ accountId: string; title: string; body: string; kind: string }> = [];
      const result = await operations.run(actor,payload.operationId,'dispatch:'+requestId,payload,async sql=>{
        const ids=cmd.action==='link'?[requestId,cmd.primaryId]:[requestId];
        const locked=await sql.query('SELECT * FROM relief_requests WHERE id=ANY($1::uuid[]) ORDER BY id FOR UPDATE',[ids]);
        const row=locked.rows.find(r=>r.id===requestId);
        if(!row) throw new ApiError(404,'REQUEST_NOT_FOUND','Không tìm thấy yêu cầu.');
        const assignment=(await sql.query('SELECT * FROM assignments WHERE request_id=$1 AND ended_at IS NULL',[requestId])).rows[0];
        if(cmd.action==='claim' && assignment?.rescuer_id===actor.id) return {id:requestId,status:assignment.progress,teamName:actor.displayName};
        if(cmd.action==='claim' && assignment) throw new ApiError(409,'TASK_TAKEN','Nhiệm vụ vừa được đội khác tiếp nhận.');
        if(row.revision!==payload.revision) throw new ApiError(409,'STALE_TASK','Nhiệm vụ đã thay đổi. Hãy tải lại.');
        if(row.primary_request_id || !['waiting','accepted'].includes(row.stage) ||
            (row.verification!=='valid' && !(row.is_emergency && row.verification!=='invalid') && cmd.action!=='return')) {
          throw new ApiError(409,'TASK_UNAVAILABLE','Yêu cầu hiện không đủ điều kiện điều phối.');
        }
        let stage=row.stage, progress=assignment?.progress??'accepted', teamName:string|null=null;
        let event:string, details:Record<string,unknown>={};
        if(cmd.action==='link') {
          const primary=locked.rows.find(r=>r.id===cmd.primaryId);
          const children=await sql.query('SELECT 1 FROM relief_requests WHERE primary_request_id=$1 LIMIT 1',[requestId]);
          if(assignment || row.stage!=='waiting' || children.rowCount || !primary ||
              primary.primary_request_id || primary.verification!=='valid' || !['waiting','accepted'].includes(primary.stage)) {
            throw new ApiError(409,'LINK_UNAVAILABLE','Chỉ liên kết yêu cầu đang chờ với yêu cầu chính hợp lệ. Không tạo chuỗi liên kết.');
          }
          await sql.query('UPDATE relief_requests SET primary_request_id=$2 WHERE id=$1',[requestId,cmd.primaryId]);
          event='linked';details={primaryId:cmd.primaryId,reason:cmd.reason};
        } else if(cmd.action==='return'||cmd.action==='progress'||cmd.action==='complete') {
          if(assignment?.rescuer_id!==actor.id) throw new ApiError(403,'NOT_ASSIGNED','Chỉ đội đang phụ trách được cập nhật.');
          teamName=actor.displayName;
          if(cmd.action==='return') {
            await sql.query('UPDATE assignments SET ended_at=clock_timestamp() WHERE id=$1',[assignment.id]);
            stage='waiting';event='returned';details={teamId:actor.id,teamName,reason:cmd.reason};
            teamName=null;
          } else if (cmd.action==='complete') {
            const evidenceIds = [...new Set(cmd.evidenceIds ?? [])];
            if (evidenceIds.length) {
              const allowedEv = await sql.query(
                `SELECT id FROM evidence WHERE id=ANY($1::uuid[]) AND owner_id=$2
                 AND kind='completion' AND (request_id IS NULL OR request_id=$3) FOR UPDATE`,
                [evidenceIds, actor.id, requestId],
              );
              if (allowedEv.rowCount !== evidenceIds.length) {
                throw new ApiError(422,'INVALID_EVIDENCE','Ảnh sau cứu trợ không hợp lệ hoặc không thuộc đội của bạn.');
              }
            }
            await sql.query('UPDATE assignments SET ended_at=clock_timestamp() WHERE id=$1',[assignment.id]);
            stage='completed';
            event='completed';
            await sql.query(
              `INSERT INTO rescue_outcomes(request_id, assignment_id, rescuer_id, people_reached, delivered_items, notes, completed_at)
               VALUES($1, $2, $3, $4, $5::jsonb, $6, clock_timestamp())
               ON CONFLICT (request_id) DO UPDATE
                 SET assignment_id=EXCLUDED.assignment_id,
                     rescuer_id=EXCLUDED.rescuer_id,
                     people_reached=EXCLUDED.people_reached,
                     delivered_items=EXCLUDED.delivered_items,
                     notes=EXCLUDED.notes,
                     completed_at=clock_timestamp()`,
              [
                requestId,
                assignment.id,
                actor.id,
                cmd.peopleReached ?? null,
                JSON.stringify(cmd.deliveredItems ?? []),
                cmd.notes ?? '',
              ],
            );
            if (evidenceIds.length) {
              await sql.query(
                'UPDATE evidence SET request_id=$1 WHERE id=ANY($2::uuid[]) AND owner_id=$3',
                [requestId, evidenceIds, actor.id],
              );
            }
            details = {
              teamId: actor.id,
              teamName,
              ...(cmd.peopleReached !== undefined ? { peopleReached: cmd.peopleReached } : {}),
              ...(cmd.deliveredItems?.length ? { deliveredItemsCount: cmd.deliveredItems.length } : {}),
              ...(evidenceIds.length ? { completionEvidenceCount: evidenceIds.length } : {}),
            };
          } else {
            if((progress==='accepted'?'travelling':progress==='travelling'?'arrived':null)!==cmd.progress) {
              throw new ApiError(409,'INVALID_PROGRESS','Hãy cập nhật tiến độ theo đúng thứ tự.');
            }
            progress=cmd.progress;event=progress;
            await sql.query('UPDATE assignments SET progress=$2 WHERE id=$1',[assignment.id,progress]);
          }
        } else {
          const teamId=cmd.action==='claim'?actor.id:cmd.teamId;
          if(assignment?.rescuer_id===teamId) throw new ApiError(409,'ALREADY_ASSIGNED','Đội này đang phụ trách nhiệm vụ.');
          const team=(await sql.query(`SELECT display_name FROM accounts WHERE id=$1 AND role='rescue'
            AND team_approved AND locked_at IS NULL AND phone_verified_at IS NOT NULL FOR SHARE`,[teamId])).rows[0];
          if(!team) throw new ApiError(422,'TEAM_NOT_AVAILABLE','Đội đích chưa đủ điều kiện hoạt động.');
          if(assignment) await sql.query('UPDATE assignments SET ended_at=clock_timestamp() WHERE id=$1',[assignment.id]);
          await sql.query('INSERT INTO assignments(id,request_id,rescuer_id) VALUES($1,$2,$3)',[randomUUID(),requestId,teamId]);
          teamName=team.display_name;
          stage='accepted';progress='accepted';event=cmd.action==='claim'?'accepted':assignment?'transferred':'assigned';
          details={teamId,teamName:team.display_name,...(cmd.action==='assign'?{reason:cmd.reason}:{}),
            ...(assignment?{previousTeamId:assignment.rescuer_id}:{})};
          if (cmd.action === 'assign') {
            const assignMsg = `Bạn vừa được điều phối nhận nhiệm vụ cứu trợ mới. Lý do: ${cmd.reason}`;
            await sql.query(
              'INSERT INTO notices(account_id,request_id,kind,message) VALUES($1,$2,$3,$4)',
              [teamId, requestId, 'task.assigned', assignMsg],
            );
            pendingPushes.push({
              accountId: teamId,
              title: 'Nhiệm vụ cứu trợ mới',
              body: assignMsg,
              kind: 'task.assigned',
            });
            if (assignment && assignment.rescuer_id !== teamId) {
              const transferMsg = `Nhiệm vụ bạn đang giữ đã được chuyển sang đội khác. Lý do: ${cmd.reason}`;
              await sql.query(
                'INSERT INTO notices(account_id,request_id,kind,message) VALUES($1,$2,$3,$4)',
                [assignment.rescuer_id, requestId, 'task.transferred', transferMsg],
              );
              pendingPushes.push({
                accountId: assignment.rescuer_id,
                title: 'Nhiệm vụ đã được điều chuyển',
                body: transferMsg,
                kind: 'task.transferred',
              });
            }
          }
        }
        if (cmd.action === 'claim' || cmd.action === 'assign') {
          pendingPushes.push({
            accountId: row.owner_id,
            title: 'Đã có đội cứu hộ tiếp nhận',
            body: `Đội ${teamName ?? 'cứu hộ'} đã tiếp nhận yêu cầu của bạn.`,
            kind: 'dispatch.accepted',
          });
        } else if (cmd.action === 'progress') {
          pendingPushes.push({
            accountId: row.owner_id,
            title: progress === 'arrived' ? 'Đội cứu hộ đã đến hiện trường' : 'Đội cứu hộ đang di chuyển',
            body: progress === 'arrived'
              ? `Đội ${teamName ?? 'cứu hộ'} đã có mặt tại vị trí yêu cầu của bạn.`
              : `Đội ${teamName ?? 'cứu hộ'} đang di chuyển đến hỗ trợ bạn.`,
            kind: `dispatch.${progress}`,
          });
        } else if (cmd.action === 'complete') {
          pendingPushes.push({
            accountId: row.owner_id,
            title: 'Đã hoàn thành hỗ trợ cứu trợ',
            body: `Đội ${teamName ?? 'cứu hộ'} đã hoàn thành nhiệm vụ. Hãy xác nhận đã nhận hỗ trợ trong ứng dụng.`,
            kind: 'dispatch.completed',
          });
        }
        const revision=(await sql.query(`UPDATE relief_requests SET stage=$2,revision=revision+1,
          updated_at=clock_timestamp() WHERE id=$1 RETURNING revision`,[requestId,stage])).rows[0].revision;
        await sql.query('INSERT INTO request_history(request_id,actor_id,action,revision,details) VALUES($1,$2,$3,$4,$5)',
          [requestId,actor.id,'dispatch.'+event,revision,details]);
        return {id:requestId,revision,status:stage==='accepted'?progress:stage,teamName};
      });
      for (const item of pendingPushes) {
        void push?.notifyAccount(item.accountId, {
          title: item.title,
          body: item.body,
          kind: item.kind,
          requestId,
        });
      }
      return result;
    }
  }
  return DispatchController;
}

function card(row:any,redacted:boolean,redactLocationText = false) {
  const summary={id:row.id,revision:row.revision,status:row.status,verification:row.verification,
    people:row.data.people,types:row.data.types,urgency:row.data.urgency,
    isEmergency:Boolean(row.is_emergency),legalBasis:row.legal_basis ?? 'consent'};
  if(redacted) return {...summary,distanceKm:row.km==null?null:Math.ceil(row.km)};
  return {...summary,
    region: redactLocationText ? '[Đã ẩn địa chỉ chi tiết]' : row.data.address,
    teamName:row.team_name,linked:row.primary_request_id!=null,
    ...(row.outcome_completed_at ? { completedAt: new Date(row.outcome_completed_at).toISOString(), peopleReached: row.outcome_people_reached } : {}),
    createdAt:row.created_at,updatedAt:row.updated_at};
}
