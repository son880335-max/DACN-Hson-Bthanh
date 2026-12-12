import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { hash } from '@node-rs/argon2';
import { createApp } from '../src/app.js';
import { ADMIN_PERMISSIONS, passwordOptions } from '../src/auth/auth.service.js';
import { loadConfig } from '../src/common/config.js';
import { createDatabase, Database } from '../src/common/database.js';
import { startTestPostgres } from './postgres.js';

let app: Awaited<ReturnType<typeof createApp>>;
let db: Database;
let postgres: Awaited<ReturnType<typeof startTestPostgres>>;
let adminToken: string;
let adminId: string;
let citizenToken: string;
let citizenId: string;
let rescueToken: string;
let rescueId: string;
const pw = randomBytes(20).toString('base64url');

const send = (method: string, url: string, token?: string, payload?: unknown) =>
  app.inject({
    method: method as any,
    url: '/api/v1' + url,
    payload: payload as any,
    headers: token ? { authorization: 'Bearer ' + token } : {},
  });

async function seedUser(name: string, phone: string, role: 'citizen' | 'rescue' | 'admin', permissions: string[] = []) {
  const id = randomUUID();
  await db.pool.query(
    `INSERT INTO accounts(id,phone,display_name,password_hash,role,permissions,phone_verified_at,team_approved,is_test_account,consent_version,consented_at)
     VALUES($1,$2,$3,$4,$5,$6,clock_timestamp(),$7,true,'2026.1',clock_timestamp())
     ON CONFLICT(phone) DO UPDATE SET
       display_name=EXCLUDED.display_name,password_hash=EXCLUDED.password_hash,role=EXCLUDED.role,
       permissions=EXCLUDED.permissions,phone_verified_at=EXCLUDED.phone_verified_at,team_approved=EXCLUDED.team_approved`,
    [id, phone, name, await hash(pw, passwordOptions), role, permissions, role === 'rescue'],
  );
  const actualId = (await db.pool.query('SELECT id FROM accounts WHERE phone=$1', [phone])).rows[0].id as string;
  const loginRes = await send('POST', '/auth/login', undefined, { phone, password: pw });
  assert.equal(loginRes.statusCode, 201, loginRes.body);
  return { id: actualId, token: loginRes.json().token as string };
}

before(async () => {
  postgres = await startTestPostgres();
  db = createDatabase(postgres.url);
  await db.migrate();
  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: postgres.url,
    LOGIN_ATTEMPTS_PER_MINUTE: '1000',
    MEDIA_DIRECTORY: await mkdtemp(join(tmpdir(), 'dacn-page50-test-')),
  });
  app = await createApp(config, db);

  await db.pool.query(
    'TRUNCATE admin_audit, offline_conflict_logs, sms_messages, fraud_reports, notices, request_history, assignments, evidence, relief_requests, team_documents, rescue_teams, sessions, accounts RESTART IDENTITY CASCADE'
  );

  const adm = await seedUser('Admin Phân Trang', '+12025550901', 'admin', [...ADMIN_PERMISSIONS]);
  adminToken = adm.token;
  adminId = adm.id;
  const cit = await seedUser('Người Dân Phân Trang', '+12025550902', 'citizen');
  citizenToken = cit.token;
  citizenId = cit.id;
  const res = await seedUser('Đội Cứu Hộ Phân Trang', '+12025550903', 'rescue');
  rescueToken = res.token;
  rescueId = res.id;
});

after(async () => {
  await app?.close();
  await db?.pool.end();
  await postgres?.stop();
});

test('All list endpoints enforce 50 items per page with clean keyset nextCursor pagination', async () => {
  const sampleData = {
    types: ['Sơ tán'],
    people: 2,
    elderly: 0,
    children: 0,
    disabled: 0,
    special: 0,
    specialNotes: '',
    description: 'Cần hỗ trợ phân trang 50 mục.',
    urgency: 'Cao',
    address: 'Xã Thủy Thanh, Thành phố Huế',
    landmark: '',
    latitude: 16.45,
    longitude: 107.62,
    locationSource: 'pin',
    locationConfirmedAt: new Date().toISOString(),
    clientActionAt: new Date().toISOString(),
    evidenceIds: [],
  };

  // 1a. Seed 53 requests for citizenId (52 completed + 1 waiting due to one_open_request_per_owner)
  const citizenReqIds: string[] = [];
  for (let i = 0; i < 53; i++) {
    const rid = randomUUID();
    citizenReqIds.push(rid);
    await db.pool.query(
      `INSERT INTO relief_requests(id, owner_id, data, latitude, longitude, stage, verification, is_emergency, client_action_at, created_at)
       VALUES($1, $2, $3::jsonb, 16.45, 107.62, $4, 'valid', false, clock_timestamp(), clock_timestamp() + ($5 || ' milliseconds')::interval)`,
      [
        rid,
        citizenId,
        JSON.stringify({ ...sampleData, description: `Yêu cầu citizen số ${i + 1}` }),
        i === 52 ? 'waiting' : 'completed',
        i,
      ],
    );
  }
  const primaryReqId = citizenReqIds[52];

  // /requests -> 50 + 3
  const reqP1 = (await send('GET', '/requests', citizenToken)).json();
  assert.equal(reqP1.items.length, 50);
  assert.ok(reqP1.nextCursor);
  const reqP2 = (await send('GET', `/requests?before=${reqP1.nextCursor}`, citizenToken)).json();
  assert.equal(reqP2.items.length, 3);
  assert.equal(reqP2.nextCursor, null);
  assert.equal(new Set([...reqP1.items.map((x: any) => x.id), ...reqP2.items.map((x: any) => x.id)]).size, 53);

  // 1b. Seed 53 waiting requests across 53 distinct citizens for /dispatch?mode=waiting & mode=admin
  const pwHash = await hash(pw, passwordOptions);
  for (let i = 0; i < 53; i++) {
    const ownerId = randomUUID();
    await db.pool.query(
      `INSERT INTO accounts(id, phone, display_name, password_hash, role, phone_verified_at, is_test_account)
       VALUES($1, $2, $3, $4, 'citizen', clock_timestamp(), true)`,
      [ownerId, `+1202555${String(2000 + i)}`, `Dân ${i + 1}`, pwHash],
    );
    await db.pool.query(
      `INSERT INTO relief_requests(id, owner_id, data, latitude, longitude, stage, verification, is_emergency, client_action_at, created_at)
       VALUES($1, $2, $3::jsonb, 16.45, 107.62, 'waiting', 'valid', false, clock_timestamp(), clock_timestamp() + ($4 || ' milliseconds')::interval)`,
      [randomUUID(), ownerId, JSON.stringify({ ...sampleData, description: `Đơn chờ ${i + 1}` }), i + 100],
    );
  }

  // /dispatch?mode=waiting (54 total: 1 + 53) & mode=admin (106 total: 53 + 53) -> 50 + remaining
  const dispP1 = (await send('GET', '/dispatch?mode=waiting', rescueToken)).json();
  assert.equal(dispP1.items.length, 50);
  assert.ok(dispP1.nextCursor);
  const dispP2 = (await send('GET', `/dispatch?mode=waiting&before=${dispP1.nextCursor}`, rescueToken)).json();
  assert.equal(dispP2.items.length, 4);
  assert.equal(dispP2.nextCursor, null);

  const admDispP1 = (await send('GET', '/dispatch?mode=admin', adminToken)).json();
  assert.equal(admDispP1.items.length, 50);
  assert.ok(admDispP1.nextCursor);

  // 2. Seed 53 visible notices + 65 filtered-out notices (floodAlerts=false)
  await send('PUT', '/auth/notification-preferences', citizenToken, {
    requestUpdates: true,
    needsInfoAlerts: true,
    taskChanges: true,
    floodAlerts: false,
  });
  for (let i = 0; i < 65; i++) {
    await db.pool.query(
      `INSERT INTO notices(account_id, request_id, kind, message) VALUES($1, NULL, 'flood_alert', $2)`,
      [citizenId, `Cảnh báo bị ẩn ${i}`],
    );
  }
  for (let i = 0; i < 53; i++) {
    await db.pool.query(
      `INSERT INTO notices(account_id, request_id, kind, message) VALUES($1, $2, 'review', $3)`,
      [citizenId, primaryReqId, `Thông báo hợp lệ ${i}`],
    );
  }
  const notP1 = (await send('GET', '/notices', citizenToken)).json();
  assert.equal(notP1.items.length, 50);
  assert.ok(notP1.nextCursor);
  const notP2 = (await send('GET', `/notices?before=${notP1.nextCursor}`, citizenToken)).json();
  assert.equal(notP2.items.length, 3);
  assert.equal(notP2.nextCursor, null);

  // 3. Seed 53 hazards -> /map/hazards
  for (let i = 0; i < 53; i++) {
    await db.pool.query(
      `INSERT INTO flood_hazards(id, kind, severity, title, description, province, latitude, longitude, radius_metres, reported_by, updated_by, updated_at)
       VALUES($1, 'road_blocked', 'danger', $2, '', 'Thành phố Huế', 16.45, 107.62, 500, $3, $3, clock_timestamp() + ($4 || ' milliseconds')::interval)`,
      [randomUUID(), `Ngập điểm ${i + 1}`, adminId, i],
    );
  }
  const hazP1 = (await send('GET', '/map/hazards', rescueToken)).json();
  assert.equal(hazP1.items.length, 50);
  assert.equal(hazP1.total, 53);
  assert.ok(hazP1.nextCursor);
  const hazP2 = (await send('GET', `/map/hazards?before=${hazP1.nextCursor}`, rescueToken)).json();
  assert.equal(hazP2.items.length, 3);
  assert.equal(hazP2.nextCursor, null);

  // 4. Seed 53 rescue teams (mixed statuses) -> /admin/teams
  const statuses = ['pending', 'rejected', 'approved', 'suspended'] as const;
  for (let i = 0; i < 53; i++) {
    const tid = randomUUID();
    const st = statuses[i % statuses.length];
    const phone = `+1202555${String(1000 + i)}`;
    await db.pool.query(
      `INSERT INTO accounts(id, phone, display_name, password_hash, role, phone_verified_at, team_approved, is_test_account)
       VALUES($1, $2, $3, $4, 'rescue', clock_timestamp(), $5, true)`,
      [tid, phone, `Đội ${i + 1}`, pwHash, st === 'approved'],
    );
    await db.pool.query(
      `INSERT INTO rescue_teams(account_id, team_name, leader_name, leader_id_number, contact_phone, province, communes, member_count, vehicles, supplies, capabilities, status, created_at)
       VALUES($1, $2, 'Đội trưởng', '012345678901', $3, 'Thành phố Huế', ARRAY['Thủy Thanh'], 5, 'Xuồng', 'Áo phao', ARRAY['Cứu hộ'], $4, clock_timestamp() + ($5 || ' milliseconds')::interval)`,
      [tid, `Đội Cứu Hộ ${i + 1}`, phone, st, i],
    );
  }
  const teamP1 = (await send('GET', '/admin/teams', adminToken)).json();
  assert.equal(teamP1.items.length, 50);
  assert.equal(teamP1.total, 53);
  assert.ok(teamP1.nextCursor);
  const teamP2 = (await send('GET', `/admin/teams?before=${teamP1.nextCursor}`, adminToken)).json();
  assert.equal(teamP2.items.length, 3);
  assert.equal(teamP2.nextCursor, null);
  assert.equal(new Set([...teamP1.items.map((x: any) => x.accountId), ...teamP2.items.map((x: any) => x.accountId)]).size, 53);

  // 5. /admin/accounts -> 109 accounts total (3 seeded + 53 citizens + 53 teams)
  const accP1 = (await send('GET', '/admin/accounts', adminToken)).json();
  assert.equal(accP1.items.length, 50);
  assert.equal(accP1.total, 109);
  assert.ok(accP1.nextCursor);
  const accP2 = (await send('GET', `/admin/accounts?before=${accP1.nextCursor}`, adminToken)).json();
  assert.equal(accP2.items.length, 50);
  assert.ok(accP2.nextCursor);
  const accP3 = (await send('GET', `/admin/accounts?before=${accP2.nextCursor}`, adminToken)).json();
  assert.equal(accP3.items.length, 9);
  assert.equal(accP3.nextCursor, null);

  // 6. Seed 53 sms_messages -> /admin/sms/queue
  for (let i = 0; i < 53; i++) {
    await db.pool.query(
      `INSERT INTO sms_messages(id, direction, phone, body, status, error_code, error_reason, created_at)
       VALUES($1, 'inbound', '+84901234567', $2, 'pending_review', 'INVALID_SMS_SYNTAX', 'Lỗi test', clock_timestamp() + ($3 || ' milliseconds')::interval)`,
      [randomUUID(), `Tin nhắn lỗi ${i + 1}`, i],
    );
  }
  const smsP1 = (await send('GET', '/admin/sms/queue', adminToken)).json();
  assert.equal(smsP1.items.length, 50);
  assert.equal(smsP1.total, 53);
  assert.ok(smsP1.nextCursor);
  const smsP2 = (await send('GET', `/admin/sms/queue?before=${smsP1.nextCursor}`, adminToken)).json();
  assert.equal(smsP2.items.length, 3);
  assert.equal(smsP2.nextCursor, null);

  // 7. Seed 53 offline conflicts -> /admin/offline-conflicts
  for (let i = 0; i < 53; i++) {
    await db.pool.query(
      `INSERT INTO offline_conflict_logs(id, task_id, rescuer_id, operation_id, action, payload, conflict_reason, resolution_status, created_at)
       VALUES($1, $2, $3, $4, 'complete', '{}'::jsonb, 'Revision conflict', 'pending', clock_timestamp() + ($5 || ' milliseconds')::interval)`,
      [randomUUID(), primaryReqId, rescueId, randomUUID(), i],
    );
  }
  const confP1 = (await send('GET', '/admin/offline-conflicts', adminToken)).json();
  assert.equal(confP1.items.length, 50);
  assert.equal(confP1.total, 53);
  assert.ok(confP1.nextCursor);
  const confP2 = (await send('GET', `/admin/offline-conflicts?before=${confP1.nextCursor}`, adminToken)).json();
  assert.equal(confP2.items.length, 3);
  assert.equal(confP2.nextCursor, null);

  // 8. Seed 53 unified audit rows (mix admin_audit + request_history) -> /admin/audit
  for (let i = 0; i < 30; i++) {
    await db.pool.query(
      `INSERT INTO admin_audit(actor_id, target_account_id, action, reason) VALUES($1, $2, 'team.approved', $3)`,
      [adminId, rescueId, `Audit ${i}`],
    );
  }
  for (let i = 0; i < 23; i++) {
    await db.pool.query(
      `INSERT INTO request_history(request_id, actor_id, action, revision, details) VALUES($1, $2, 'dispatch.assigned', 1, '{}'::jsonb)`,
      [primaryReqId, adminId],
    );
  }
  const audP1 = (await send('GET', '/admin/audit', adminToken)).json();
  assert.equal(audP1.items.length, 50);
  assert.ok(audP1.nextCursor);
  const audP2 = (await send('GET', `/admin/audit?before=${encodeURIComponent(audP1.nextCursor)}`, adminToken)).json();
  assert.equal(audP2.items.length, 3);
  assert.equal(audP2.nextCursor, null);
  assert.equal(new Set([...audP1.items.map((x: any) => x.id), ...audP2.items.map((x: any) => x.id)]).size, 53);

  // 9. Seed 53 fraud reports -> /requests/:id/reports
  for (let i = 0; i < 53; i++) {
    await db.pool.query(
      `INSERT INTO fraud_reports(id, request_id, reporter_id, reason, created_at)
       VALUES($1, $2, $3, $4, clock_timestamp() + ($5 || ' milliseconds')::interval)`,
      [randomUUID(), primaryReqId, rescueId, `Báo cáo nghi vấn ${i + 1}`, i],
    );
  }
  const repP1 = (await send('GET', `/requests/${primaryReqId}/reports`, adminToken)).json();
  assert.equal(repP1.items.length, 50);
  assert.ok(repP1.nextCursor);
  const repP2 = (await send('GET', `/requests/${primaryReqId}/reports?before=${repP1.nextCursor}`, adminToken)).json();
  assert.equal(repP2.items.length, 3);
  assert.equal(repP2.nextCursor, null);

  // 10. Verify limit > 50 is rejected with 422 on 50-slot endpoints
  for (const path of [
    '/requests?limit=51',
    '/dispatch?mode=waiting&limit=51',
    '/notices?limit=51',
    '/map/hazards?limit=51',
    '/admin/teams?limit=51',
    '/admin/accounts?limit=51',
    '/admin/sms/queue?limit=51',
    '/admin/offline-conflicts?limit=51',
  ]) {
    const bad = await send('GET', path, adminToken);
    assert.equal(bad.statusCode, 422, `${path} -> ${bad.statusCode}`);
  }
});
