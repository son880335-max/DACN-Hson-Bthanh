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
import { runMaintenance } from '../src/common/maintenance.js';
import { LocalObjectStorage } from '../src/evidence/storage.js';
import { startTestPostgres } from './postgres.js';

let app: Awaited<ReturnType<typeof createApp>>;
let db: Database;
let postgres: Awaited<ReturnType<typeof startTestPostgres>>;
let config: ReturnType<typeof loadConfig>;
const pw = randomBytes(20).toString('base64url');

const send = (method: string, url: string, token?: string, payload?: unknown, revision?: number, headers: Record<string, string> = {}) =>
  app.inject({
    method: method as any,
    url: '/api/v1' + url,
    payload: payload as any,
    headers: {
      ...(token ? { authorization: 'Bearer ' + token } : {}),
      ...(revision ? { 'if-match': `"${revision}"` } : {}),
      ...headers,
    },
  });

async function seedAccount(
  name: string,
  phone: string,
  role: 'citizen' | 'rescue' | 'admin' = 'citizen',
  permissions: string[] = [],
  options: { consented?: boolean; teamApproved?: boolean } = {},
) {
  const id = randomUUID();
  const consented = options.consented ?? true;
  const teamApproved = options.teamApproved ?? (role === 'rescue');
  await db.pool.query(
    `INSERT INTO accounts(id, phone, display_name, password_hash, role, permissions, phone_verified_at, team_approved, is_test_account, consent_version, consented_at, consent_withdrawn_at)
     VALUES($1, $2, $3, $4, $5, $6, clock_timestamp(), $7, true, $8, $9, NULL)`,
    [
      id,
      phone,
      name,
      await hash(pw, passwordOptions),
      role,
      permissions,
      teamApproved,
      consented ? '2026.1' : null,
      consented ? new Date() : null,
    ],
  );
  const loginRes = await send('POST', '/auth/login', undefined, { phone, password: pw });
  assert.equal(loginRes.statusCode, 201, loginRes.body);
  return { id, token: loginRes.json().token as string };
}

function baseRequestData(override: Record<string, unknown> = {}) {
  return {
    types: ['Nước uống'],
    people: 3,
    elderly: 0,
    children: 0,
    disabled: 0,
    special: 0,
    specialNotes: 'Ghi chú sức khỏe thử nghiệm',
    description: 'Cần nước uống và hỗ trợ.',
    urgency: 'Cao',
    address: 'Thôn Nam Hải, Chương Mỹ, Hà Nội',
    landmark: 'Gần đình làng',
    latitude: 20.8841,
    longitude: 105.6215,
    locationSource: 'pin',
    locationConfirmedAt: new Date().toISOString(),
    clientActionAt: new Date().toISOString(),
    evidenceIds: [],
    ...override,
  };
}

before(async () => {
  postgres = await startTestPostgres();
  db = createDatabase(postgres.url);
  await db.migrate();
  config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: postgres.url,
    LOGIN_ATTEMPTS_PER_MINUTE: '1000',
    DEMO_AUTO_VERIFY: 'true',
    MEDIA_DIRECTORY: await mkdtemp(join(tmpdir(), 'dacn-legal-test-')),
  });
  app = await createApp(config, db);
});

after(async () => {
  await app?.close();
  await db?.pool.end();
  await postgres?.stop();
});

test('Guest public map overview returns hazards only with 0 PII even when open requests exist', async () => {
  await db.pool.query('TRUNCATE operation_receipts,notices,fraud_reports,request_history,evidence,assignments,relief_requests,flood_hazards RESTART IDENTITY CASCADE');
  const cit = await seedAccount('Guest Test Citizen', '+84911000101', 'citizen');
  const admin = await seedAccount('Guest Test Admin', '+84911000102', 'admin', [...ADMIN_PERMISSIONS]);

  const reqRes = await send('POST', '/requests', cit.token, {
    operationId: randomUUID(),
    data: baseRequestData({ address: 'Số 99 Đường Bí Mật' }),
  });
  assert.equal(reqRes.statusCode, 201, reqRes.body);

  const hazDanger = await send('POST', '/map/hazards', admin.token, {
    kind: 'flood_zone',
    severity: 'danger',
    title: 'Ngập sâu ĐT605',
    description: 'Nước chảy xiết',
    province: 'Thành phố Đà Nẵng',
    latitude: 16.01,
    longitude: 108.15,
    radiusMetres: 500,
  });
  assert.equal(hazDanger.statusCode, 201, hazDanger.body);

  const hazLight = await send('POST', '/map/hazards', admin.token, {
    kind: 'road_blocked',
    severity: 'light',
    title: 'Ngập nhẹ phố Huế',
    description: 'Ngập 20cm',
    province: 'Thành phố Hà Nội',
    latitude: 21.01,
    longitude: 105.85,
    radiusMetres: 300,
  });
  assert.equal(hazLight.statusCode, 201, hazLight.body);

  const publicAll = await send('GET', '/public/map/overview');
  assert.equal(publicAll.statusCode, 200, publicAll.body);
  const bodyAll = publicAll.json();
  assert.deepEqual(bodyAll.heatPoints, []);
  assert.equal(bodyAll.myRequest, null);
  assert.equal(bodyAll.hazards.length, 2);
  assert.ok(!publicAll.body.includes('Số 99 Đường Bí Mật'));
  assert.ok(!publicAll.body.includes('+84911000101'));

  const publicFiltered = await send('GET', '/public/map/overview?severity=danger&province=' + encodeURIComponent('Thành phố Đà Nẵng'));
  assert.equal(publicFiltered.statusCode, 200);
  assert.equal(publicFiltered.json().hazards.length, 1);
  assert.equal(publicFiltered.json().hazards[0].severity, 'danger');
});

test('SOS vital_interest bypasses consent, is prioritized first, blocks 2nd open request, and filters admin export emergencyOnly=1', async () => {
  await db.pool.query('TRUNCATE operation_receipts,notices,fraud_reports,request_history,evidence,assignments,relief_requests RESTART IDENTITY CASCADE');
  const unconsentedCitizen = await seedAccount('No Consent Citizen', '+84911000201', 'citizen', [], { consented: false });
  const consentedCitizen = await seedAccount('Consented Citizen', '+84911000202', 'citizen', [], { consented: true });
  const admin = await seedAccount('SOS Admin', '+84911000203', 'admin', [...ADMIN_PERMISSIONS]);
  const rescue = await seedAccount('SOS Rescue', '+84911000204', 'rescue');

  // 1. Normal request without consent -> 422 CONSENT_REQUIRED
  const normalNoConsent = await send('POST', '/requests', unconsentedCitizen.token, {
    operationId: randomUUID(),
    data: baseRequestData({ isEmergency: false, legalBasis: 'consent' }),
  });
  assert.equal(normalNoConsent.statusCode, 422, normalNoConsent.body);
  assert.equal(normalNoConsent.json().code, 'CONSENT_REQUIRED');

  // 2. Normal request from consented citizen -> 201
  const normalOk = await send('POST', '/requests', consentedCitizen.token, {
    operationId: randomUUID(),
    data: baseRequestData({ urgency: 'Khẩn cấp', isEmergency: false, legalBasis: 'consent', description: 'Đơn thường khẩn cấp' }),
  });
  assert.equal(normalOk.statusCode, 201, normalOk.body);
  const normalReqId = normalOk.json().requestId as string;

  // 3. SOS vital_interest from unconsented citizen -> 201 AND immediately valid for Rescue waiting queue
  const sosOk = await send('POST', '/requests', unconsentedCitizen.token, {
    operationId: randomUUID(),
    data: baseRequestData({
      isEmergency: true,
      legalBasis: 'vital_interest',
      description: '',
      address: 'Vị trí GPS (37.41721, -122.09526)',
      urgency: 'Trung bình', // must be forced to Khẩn cấp
    }),
  });
  assert.equal(sosOk.statusCode, 201, sosOk.body);
  assert.equal(sosOk.json().isEmergency, true);
  assert.equal(sosOk.json().legalBasis, 'vital_interest');
  assert.equal(sosOk.json().verification, 'valid');
  const sosReqId = sosOk.json().requestId as string;

  const sosDetail = await send('GET', `/requests/${sosReqId}`, unconsentedCitizen.token);
  assert.equal(sosDetail.statusCode, 200);
  assert.equal(sosDetail.json().data.description, 'Báo cáo khẩn cấp SOS cần cứu hộ ngay.');
  assert.equal(sosDetail.json().data.urgency, 'Khẩn cấp');

  // 4. 2nd open request per citizen (even SOS) is still blocked -> 409 OPEN_REQUEST_EXISTS
  const secondSos = await send('POST', '/requests', unconsentedCitizen.token, {
    operationId: randomUUID(),
    data: baseRequestData({ isEmergency: true, legalBasis: 'vital_interest', description: '' }),
  });
  assert.equal(secondSos.statusCode, 409);
  assert.equal(secondSos.json().code, 'OPEN_REQUEST_EXISTS');

  // 5. Verify SOS is IMMEDIATELY visible BEFORE normal request in dispatch & admin dashboard (no manual verify needed!)
  await db.pool.query("UPDATE relief_requests SET verification = 'valid' WHERE id = $1", [normalReqId]);

  const waiting = await send('GET', '/dispatch?mode=waiting', rescue.token);
  assert.equal(waiting.statusCode, 200, waiting.body);
  assert.equal(waiting.json().items[0].id, sosReqId);
  assert.equal(waiting.json().items[0].isEmergency, true);
  assert.equal(waiting.json().items[0].legalBasis, 'vital_interest');

  const dash = await send('GET', '/admin/dashboard', admin.token);
  assert.equal(dash.statusCode, 200);
  assert.equal(dash.json().priorityQueue[0].id, sosReqId);
  assert.equal(dash.json().priorityQueue[0].isEmergency, true);
  assert.ok(dash.json().totals.approvedTeams >= 1, 'Must count approved rescue accounts even without rescue_teams row');
  assert.ok(dash.json().totals.emergencyOpen >= 1);
  assert.ok(!dash.json().byArea.some((a: any) => String(a.area).includes('-122.09526)')));
  assert.ok(dash.json().byArea.some((a: any) => a.area === 'Theo tọa độ GPS'));

  // 6. Export report with emergencyOnly=1 (JSON & CSV)
  const exportJson = await send('GET', '/admin/reports/export?format=json&emergencyOnly=1', admin.token);
  assert.equal(exportJson.statusCode, 200, exportJson.body);
  assert.equal(exportJson.json().count, 1);
  assert.equal(exportJson.json().items[0].id, sosReqId);
  assert.equal(exportJson.json().items[0].legalBasis, 'vital_interest');

  const exportCsv = await send('GET', '/admin/reports/export?format=csv&emergencyOnly=1', admin.token);
  assert.equal(exportCsv.statusCode, 200);
  assert.ok(exportCsv.body.includes('"Khẩn cấp SOS"'));
  assert.ok(exportCsv.body.includes('"Căn cứ pháp lý"'));
  assert.ok(exportCsv.body.includes('vital_interest'));
});

test('Rescue offline-bundle never returns completed, cancelled, or invalid tasks', async () => {
  await db.pool.query('TRUNCATE operation_receipts,notices,fraud_reports,request_history,evidence,assignments,relief_requests RESTART IDENTITY CASCADE');
  const rescue = await seedAccount('Bundle Rescue', '+84911000301', 'rescue');
  const c1 = await seedAccount('Bundle C1', '+84911000302', 'citizen');
  const c2 = await seedAccount('Bundle C2', '+84911000303', 'citizen');
  const c3 = await seedAccount('Bundle C3', '+84911000304', 'citizen');

  const idActive = (await send('POST', '/requests', c1.token, { operationId: randomUUID(), data: baseRequestData({ isEmergency: true, legalBasis: 'vital_interest' }) })).json().requestId;
  const idInvalid = (await send('POST', '/requests', c2.token, { operationId: randomUUID(), data: baseRequestData() })).json().requestId;
  const idCompleted = (await send('POST', '/requests', c3.token, { operationId: randomUUID(), data: baseRequestData() })).json().requestId;

  await db.transaction(async sql => {
    await sql.query("UPDATE relief_requests SET verification='valid', stage='accepted' WHERE id = ANY($1::uuid[])", [[idActive, idInvalid, idCompleted]]);
    for (const reqId of [idActive, idInvalid, idCompleted]) {
      await sql.query('INSERT INTO assignments(id, request_id, rescuer_id) VALUES($1, $2, $3)', [randomUUID(), reqId, rescue.id]);
    }
    await sql.query("UPDATE relief_requests SET verification='invalid' WHERE id=$1", [idInvalid]);
    await sql.query("UPDATE relief_requests SET stage='completed' WHERE id=$1", [idCompleted]);
    await sql.query('UPDATE assignments SET ended_at=clock_timestamp() WHERE request_id=$1', [idCompleted]);
  });

  const bundleRes = await send('GET', '/dispatch/offline-bundle', rescue.token);
  assert.equal(bundleRes.statusCode, 200, bundleRes.body);
  const ids = bundleRes.json().tasks.map((t: any) => t.id);
  assert.deepEqual(ids, [idActive]);
  assert.equal(bundleRes.json().tasks[0].isEmergency, true);
  assert.equal(bundleRes.json().tasks[0].legalBasis, 'vital_interest');
});

test('BVDLCN 2025: maintenance strips specialNotes, append-only triggers on audit tables, my-data, withdraw consent, delete account', async () => {
  await db.pool.query('TRUNCATE accounts,operation_receipts,notices,fraud_reports,request_history,evidence,assignments,relief_requests RESTART IDENTITY CASCADE');
  const cit = await seedAccount('PDPL Citizen', '+84911000401', 'citizen');
  const rescue = await seedAccount('PDPL Rescue', '+84911000402', 'rescue');
  const admin1 = await seedAccount('PDPL Admin 1', '+84911000403', 'admin', [...ADMIN_PERMISSIONS]);
  const admin2 = await seedAccount('PDPL Admin 2', '+84911000404', 'admin', [...ADMIN_PERMISSIONS]);

  const reqRes = await send('POST', '/requests', cit.token, {
    operationId: randomUUID(),
    data: baseRequestData({ specialNotes: 'Bệnh tim nặng cần thuốc insulin' }),
  });
  assert.equal(reqRes.statusCode, 201, reqRes.body);
  const reqId = reqRes.json().requestId as string;

  // Admin views request -> creates access_audit row; Admin locks/unlocks rescue? No, trigger test via admin_audit insert
  await send('GET', `/requests/${reqId}`, admin1.token);

  // 1. Append-only triggers on admin_audit & access_audit
  await db.pool.query(
    "INSERT INTO admin_audit(actor_id, target_account_id, action, reason) VALUES($1, $2, 'test.action', 'Testing trigger')",
    [admin1.id, cit.id],
  );
  await assert.rejects(() => db.pool.query("UPDATE admin_audit SET reason='tampered'"), /append only/);
  await assert.rejects(() => db.pool.query('DELETE FROM admin_audit'), /append only/);
  await assert.rejects(() => db.pool.query("UPDATE access_audit SET kind='tampered'"), /append only/);
  await assert.rejects(() => db.pool.query('DELETE FROM access_audit'), /append only/);

  // 2. GET /auth/my-data
  const myDataRes = await send('GET', '/auth/my-data', cit.token);
  assert.equal(myDataRes.statusCode, 200, myDataRes.body);
  const myData = myDataRes.json();
  assert.equal(myData.account.id, cit.id);
  assert.equal(myData.requests.length, 1);
  assert.ok(myData.recentAccessAudits.length >= 1);

  // 3. DELETE /auth/consent -> subsequent normal request returns 422 CONSENT_REQUIRED
  const withdrawRes = await send('DELETE', '/auth/consent', cit.token);
  assert.equal(withdrawRes.statusCode, 200, withdrawRes.body);
  assert.equal(withdrawRes.json().withdrawn, true);

  // Cancel current open request first so we can test normal creation blocked by withdrawn consent
  await send('POST', `/requests/${reqId}/cancel`, cit.token, { operationId: randomUUID(), confirmed: true }, 1);
  const afterWithdrawNormal = await send('POST', '/requests', cit.token, {
    operationId: randomUUID(),
    data: baseRequestData({ isEmergency: false, legalBasis: 'consent' }),
  });
  assert.equal(afterWithdrawNormal.statusCode, 422);
  assert.equal(afterWithdrawNormal.json().code, 'CONSENT_REQUIRED');

  // 4. DELETE /auth/account blocked when open request exists (create SOS first)
  const sosId = (await send('POST', '/requests', cit.token, {
    operationId: randomUUID(),
    data: baseRequestData({ isEmergency: true, legalBasis: 'vital_interest', description: '' }),
  })).json().requestId as string;

  const delBlockedOpen = await send('DELETE', '/auth/account', cit.token, { password: pw, confirmed: true });
  assert.equal(delBlockedOpen.statusCode, 409, delBlockedOpen.body);
  assert.equal(delBlockedOpen.json().code, 'ACTIVE_WORK_EXISTS');

  // Assign to rescue -> rescue also blocked from deleting account while active assignment exists
  await db.pool.query("UPDATE relief_requests SET verification='valid' WHERE id=$1", [sosId]);
  await send('POST', `/dispatch/${sosId}/actions`, rescue.token, { operationId: randomUUID(), revision: 1, command: { action: 'claim' } });
  const delRescueBlocked = await send('DELETE', '/auth/account', rescue.token, { password: pw, confirmed: true });
  assert.equal(delRescueBlocked.statusCode, 409);
  assert.equal(delRescueBlocked.json().code, 'ACTIVE_WORK_EXISTS');

  // Return & cancel SOS so citizen has no open work, then verify wrong password -> 401, correct password -> 200 deleted
  await send('POST', `/dispatch/${sosId}/actions`, rescue.token, { operationId: randomUUID(), revision: 2, command: { action: 'return', reason: 'Hoàn tất kiểm thử' } });
  await send('POST', `/requests/${sosId}/cancel`, cit.token, { operationId: randomUUID(), confirmed: true }, 3);

  const wrongPwDel = await send('DELETE', '/auth/account', cit.token, { password: 'WrongPassword!', confirmed: true });
  assert.equal(wrongPwDel.statusCode, 401);

  const delOk = await send('DELETE', '/auth/account', cit.token, { password: pw, confirmed: true });
  assert.equal(delOk.statusCode, 200, delOk.body);
  assert.equal(delOk.json().deleted, true);

  // Old token revoked & account anonymized
  assert.equal((await send('GET', '/auth/me', cit.token)).statusCode, 401);
  const anonAcc = (await db.pool.query('SELECT display_name, phone, deleted_at, locked_at FROM accounts WHERE id=$1', [cit.id])).rows[0];
  assert.equal(anonAcc.display_name, 'Tài khoản đã xóa');
  assert.equal(anonAcc.phone, `deleted:${cit.id}`);
  assert.ok(anonAcc.deleted_at);
  assert.ok(anonAcc.locked_at);

  // Last admin with accounts:manage protection: lock admin2 first, then admin1 cannot delete self
  await send('POST', `/admin/accounts/${admin2.id}/lock`, admin1.token, { reason: 'Tạm khóa admin phụ' });
  const delLastAdmin = await send('DELETE', '/auth/account', admin1.token, { password: pw, confirmed: true });
  assert.equal(delLastAdmin.statusCode, 409);
  assert.equal(delLastAdmin.json().code, 'ACTIVE_WORK_EXISTS');

  // 5. maintenance.ts strips both specialNotes and specialNeedsNote
  await db.pool.query(
    `UPDATE relief_requests
     SET stage='completed',
         cancelled_at = NULL,
         pii_redacted_at = NULL,
         updated_at = clock_timestamp() - interval '91 days',
         data = data || '{"specialNeedsNote":"Legacy note"}'::jsonb
     WHERE id=$1`,
    [reqId],
  );
  await runMaintenance(db, new LocalObjectStorage(config.mediaDirectory), {
    dryRun: false,
    retentionDays: 30,
    piiRetentionDays: 90,
  });
  const redactedRow = (await db.pool.query('SELECT data FROM relief_requests WHERE id=$1', [reqId])).rows[0];
  assert.equal(redactedRow.data.specialNotes, undefined);
  assert.equal(redactedRow.data.specialNeedsNote, undefined);
});

test('Rescue team constraints & security: suspend/lock auto-releases tasks, last document protected, identity change rechecks, flood_alert notice', async () => {
  await db.pool.query('TRUNCATE operation_receipts,notices,fraud_reports,request_history,evidence,assignments,relief_requests,flood_hazards RESTART IDENTITY CASCADE');
  const admin = await seedAccount('Sec Admin', '+84911000501', 'admin', [...ADMIN_PERMISSIONS]);
  const cit = await seedAccount('Sec Citizen', '+84911000502', 'citizen');

  // 1. Register rescue team with CCCD, upload 1 PDF, approve
  const teamPhone = '+84916' + Math.floor(100000 + Math.random() * 800000);
  const reg = await send('POST', '/teams/register', undefined, {
    phone: teamPhone,
    password: 'TeamPassword123!',
    teamName: 'Đội An Toàn 01',
    leaderName: 'Trần Văn Minh',
    leaderIdNumber: '001092004882',
    contactPhone: teamPhone,
    province: 'Thành phố Hà Nội',
    communes: ['Xã Nam Phương Tiến'],
    memberCount: 5,
  });
  assert.equal(reg.statusCode, 201, reg.body);

  const login = await send('POST', '/auth/login', undefined, { phone: teamPhone, password: 'TeamPassword123!' });
  assert.equal(login.statusCode, 201);
  const teamToken = login.json().token as string;
  const teamId = login.json().account.id as string;

  const pdfBoundary = 'pdf-' + randomUUID();
  const pdfPayload = Buffer.concat([
    Buffer.from(`--${pdfBoundary}\r\nContent-Disposition: form-data; name="title"\r\n\r\nGiấy phép cứu hộ\r\n--${pdfBoundary}\r\nContent-Disposition: form-data; name="document"; filename="doc.pdf"\r\nContent-Type: application/pdf\r\n\r\n`),
    Buffer.from('%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF'),
    Buffer.from(`\r\n--${pdfBoundary}--\r\n`),
  ]);
  const upDoc = await app.inject({
    method: 'POST',
    url: '/api/v1/teams/me/documents',
    payload: pdfPayload,
    headers: { authorization: 'Bearer ' + teamToken, 'content-type': 'multipart/form-data; boundary=' + pdfBoundary },
  });
  assert.equal(upDoc.statusCode, 201, upDoc.body);
  const docId = upDoc.json().id as string;

  // Masking CCCD on listTeams vs full on getTeamDetail & getMyTeam
  const teamList = await send('GET', '/admin/teams', admin.token);
  const listedTeam = teamList.json().items.find((t: any) => t.accountId === teamId);
  assert.equal(listedTeam.leaderIdNumber, '********4882');
  const teamDetail = await send('GET', `/admin/teams/${teamId}`, admin.token);
  assert.equal(teamDetail.json().leaderIdNumber, '001092004882');

  assert.equal((await send('POST', `/admin/teams/${teamId}/review`, admin.token, { decision: 'approved', reason: '' })).statusCode, 201);

  // 2. Approved team cannot upload/delete verification documents & cannot change identity/communes, only 4 operational fields
  const delLastDoc = await send('DELETE', `/teams/me/documents/${docId}`, teamToken);
  assert.equal(delLastDoc.statusCode, 403, delLastDoc.body);
  assert.equal(delLastDoc.json().code, 'TEAM_APPROVED_DOCUMENTS_LOCKED');

  const upDocAfterApprove = await app.inject({
    method: 'POST',
    url: '/api/v1/teams/me/documents',
    payload: pdfPayload,
    headers: { authorization: 'Bearer ' + teamToken, 'content-type': 'multipart/form-data; boundary=' + pdfBoundary },
  });
  assert.equal(upDocAfterApprove.statusCode, 403, upDocAfterApprove.body);
  assert.equal(upDocAfterApprove.json().code, 'TEAM_APPROVED_DOCUMENTS_LOCKED');

  // 3. Approved team claims task -> suspend team auto-releases task to waiting
  const reqId = (await send('POST', '/requests', cit.token, { operationId: randomUUID(), data: baseRequestData() })).json().requestId as string;
  await db.pool.query("UPDATE relief_requests SET verification='valid' WHERE id=$1", [reqId]);
  assert.equal((await send('POST', `/dispatch/${reqId}/actions`, teamToken, { operationId: randomUUID(), revision: 1, command: { action: 'claim' } })).statusCode, 201);

  const suspendRes = await send('POST', `/admin/teams/${teamId}/review`, admin.token, { decision: 'suspended', reason: 'Tạm đình chỉ kiểm tra' });
  assert.equal(suspendRes.statusCode, 201);

  const reqAfterSuspend = (await send('GET', `/requests/${reqId}`, admin.token)).json();
  assert.equal(reqAfterSuspend.stage, 'waiting');
  assert.ok(reqAfterSuspend.history.some((h: any) => h.action === 'dispatch.returned' && h.details?.autoReleased === true));

  // Re-approve, re-claim, then lock account -> also auto-releases task to waiting
  assert.equal((await send('POST', `/admin/teams/${teamId}/review`, admin.token, { decision: 'approved', reason: '' })).statusCode, 201);
  assert.equal((await send('POST', `/dispatch/${reqId}/actions`, teamToken, { operationId: randomUUID(), revision: reqAfterSuspend.revision, command: { action: 'claim' } })).statusCode, 201);

  const lockRes = await send('POST', `/admin/accounts/${teamId}/lock`, admin.token, { reason: 'Khóa tài khoản đội kiểm thử' });
  assert.equal(lockRes.statusCode, 201);
  const reqAfterLock = (await send('GET', `/requests/${reqId}`, admin.token)).json();
  assert.equal(reqAfterLock.stage, 'waiting');

  // Unlock team, verify locked session was revoked, identity change blocked (403), and 4 operational fields editable while staying approved
  await send('POST', `/admin/accounts/${teamId}/unlock`, admin.token, { reason: 'Mở lại' });
  assert.equal((await send('GET', '/auth/me', teamToken)).statusCode, 401);
  const relogin = await send('POST', '/auth/login', undefined, { phone: teamPhone, password: 'TeamPassword123!' });
  assert.equal(relogin.statusCode, 201, relogin.body);
  const teamToken2 = relogin.json().token as string;
  const blockedIdentity = await send('PUT', '/teams/me', teamToken2, {
    teamName: 'Đội An Toàn 01 Đã Đổi Tên',
    leaderName: 'Trần Văn Minh',
    leaderIdNumber: '001092004882',
    contactPhone: teamPhone,
    province: 'Thành phố Hà Nội',
    communes: ['Xã Nam Phương Tiến'],
    memberCount: 5,
  });
  assert.equal(blockedIdentity.statusCode, 403, blockedIdentity.body);
  assert.equal(blockedIdentity.json().code, 'TEAM_PROFILE_LOCKED');

  const updateOps = await send('PUT', '/teams/me', teamToken2, {
    memberCount: 9,
    vehicles: '03 ca nô cao tốc',
    supplies: '30 áo phao',
    capabilities: 'Cứu hộ đêm, sơ cấp cứu',
  });
  assert.equal(updateOps.statusCode, 200, updateOps.body);
  assert.equal(updateOps.json().status, 'approved');
  assert.equal(updateOps.json().memberCount, 9);
  assert.equal(updateOps.json().vehicles, '03 ca nô cao tốc');

  // 4. createHazard with severity='danger' creates flood_alert notice (request_id=NULL) for active verified citizen
  const hazRes = await send('POST', '/map/hazards', admin.token, {
    kind: 'flood_zone',
    severity: 'danger',
    title: 'Lũ quét Chương Mỹ',
    description: 'Nước dâng nhanh trên 1.5m',
    province: 'Thành phố Hà Nội',
    latitude: 20.88,
    longitude: 105.62,
    radiusMetres: 1000,
  });
  assert.equal(hazRes.statusCode, 201, hazRes.body);
  const notices = await send('GET', '/notices', cit.token);
  assert.equal(notices.statusCode, 200);
  const alertNotice = notices.json().items.find((n: any) => n.kind === 'flood_alert');
  assert.ok(alertNotice, 'Must generate flood_alert notice for active citizen');
  assert.equal(alertNotice.requestId, null);
  assert.equal(alertNotice.category, 'floodAlerts');
});

