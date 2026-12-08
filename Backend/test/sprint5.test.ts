import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { hash } from '@node-rs/argon2';
import sharp from 'sharp';
import { createApp } from '../src/app.js';
import { ADMIN_PERMISSIONS, passwordOptions } from '../src/auth/auth.service.js';
import { loadConfig } from '../src/common/config.js';
import { createDatabase, Database } from '../src/common/database.js';
import { startTestPostgres } from './postgres.js';

let app: Awaited<ReturnType<typeof createApp>>;
let db: Database;
let postgres: Awaited<ReturnType<typeof startTestPostgres>>;
let superAdminToken: string;
let superAdminId: string;
let reviewerAdminToken: string;
let citizenToken: string;
let otherCitizenToken: string;
let rescueToken: string;
let rescue2Token: string;
let reviewerAdminId: string;
let rescue2Id: string;
const pw = randomBytes(20).toString('base64url');

const send = (method: string, url: string, token?: string, payload?: unknown, revision?: number) =>
  app.inject({
    method: method as any,
    url: '/api/v1' + url,
    payload: payload as any,
    headers: {
      ...(token ? { authorization: 'Bearer ' + token } : {}),
      ...(revision ? { 'if-match': `"${revision}"` } : {}),
    },
  });

async function seedAccount(name: string, phone: string, role: 'citizen' | 'rescue' | 'admin', permissions: string[] = []) {
  const id = randomUUID();
  await db.pool.query(
    `INSERT INTO accounts(id,phone,display_name,password_hash,role,permissions,phone_verified_at,team_approved,is_test_account,consent_version,consented_at,consent_withdrawn_at)
     VALUES($1,$2,$3,$4,$5,$6,clock_timestamp(),$7,true,'2026.1',clock_timestamp(),NULL)
     ON CONFLICT(phone) DO UPDATE SET
       display_name = EXCLUDED.display_name,
       password_hash = EXCLUDED.password_hash,
       role = EXCLUDED.role,
       permissions = EXCLUDED.permissions,
       phone_verified_at = EXCLUDED.phone_verified_at,
       team_approved = EXCLUDED.team_approved,
       consent_version = '2026.1',
       consented_at = COALESCE(accounts.consented_at, clock_timestamp()),
       consent_withdrawn_at = NULL,
       locked_at = NULL
     RETURNING id`,
    [id, phone, name, await hash(pw, passwordOptions), role, permissions, role === 'rescue'],
  );
  const res = await db.pool.query('SELECT id FROM accounts WHERE phone=$1', [phone]);
  const actualId = res.rows[0].id as string;
  const loginRes = await send('POST', '/auth/login', undefined, { phone, password: pw });
  assert.equal(loginRes.statusCode, 201, loginRes.body);
  return { id: actualId, token: loginRes.json().token as string };
}

async function createSampleRequest(token: string, override: Record<string, unknown> = {}) {
  return send('POST', '/requests', token, {
    operationId: randomUUID(),
    data: {
      types: ['Sơ tán', 'Nước uống'],
      people: 4,
      elderly: 1,
      children: 1,
      disabled: 0,
      special: 0,
      specialNotes: '',
      description: 'Cần hỗ trợ nhu yếu phẩm và di chuyển khỏi vùng ngập.',
      urgency: 'Khẩn cấp',
      address: 'Xã Nam Phương Tiến, Hà Nội',
      landmark: 'Gần cầu Bùi',
      latitude: 20.881234,
      longitude: 105.612345,
      locationSource: 'pin',
      locationConfirmedAt: new Date().toISOString(),
      clientActionAt: new Date().toISOString(),
      evidenceIds: [],
      ...override,
    },
  });
}

async function uploadMultipartImage(token: string, metadata: Record<string, unknown>) {
  const png = await sharp({
    create: { width: 64, height: 64, channels: 3, background: { r: 20, g: 110, b: 95 } },
  }).png().toBuffer();
  const boundary = '----sprint5Boundary' + randomUUID().replace(/-/g, '');
  const metaJson = JSON.stringify(metadata);
  const headerPart = `--${boundary}\r\nContent-Disposition: form-data; name="metadata"\r\n\r\n${metaJson}\r\n`;
  const imagePartHeader = `--${boundary}\r\nContent-Disposition: form-data; name="image"; filename="after.png"\r\nContent-Type: image/png\r\n\r\n`;
  const payload = Buffer.concat([
    Buffer.from(headerPart, 'utf8'),
    Buffer.from(imagePartHeader, 'utf8'),
    png,
    Buffer.from(`\r\n--${boundary}--\r\n`, 'utf8'),
  ]);
  return app.inject({
    method: 'POST',
    url: '/api/v1/evidence',
    payload,
    headers: {
      authorization: 'Bearer ' + token,
      'content-type': `multipart/form-data; boundary=${boundary}`,
    },
  });
}

before(async () => {
  postgres = await startTestPostgres();
  db = createDatabase(postgres.url);
  await db.migrate();
  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: postgres.url,
    LOGIN_ATTEMPTS_PER_MINUTE: '1000',
    MEDIA_DIRECTORY: await mkdtemp(join(tmpdir(), 'dacn-sprint5-test-')),
  });
  app = await createApp(config, db);

  const superAdmin = await seedAccount('Admin Tổng', '+12025550201', 'admin', [...ADMIN_PERMISSIONS]);
  superAdminToken = superAdmin.token;
  superAdminId = superAdmin.id;

  const reviewerAdmin = await seedAccount('Admin Xác Minh', '+12025550202', 'admin', ['requests:read', 'requests:review']);
  reviewerAdminToken = reviewerAdmin.token;
  reviewerAdminId = reviewerAdmin.id;

  citizenToken = (await seedAccount('=CMD|calc Người Dân', '+12025550203', 'citizen')).token;
  otherCitizenToken = (await seedAccount('Người Dân Khác', '+12025550204', 'citizen')).token;
  rescueToken = (await seedAccount('Đội Cứu Hộ 1', '+12025550205', 'rescue')).token;
  const r2 = await seedAccount('Đội Cứu Hộ 2', '+12025550206', 'rescue');
  rescue2Token = r2.token;
  rescue2Id = r2.id;
});

after(async () => {
  await app?.close();
  await db?.pool.end();
  await postgres?.stop();
});

test('US-081..090: completion (1-tap & full outcome + completion photo), history PII redaction, and citizen feedback without reopening (BR16)', async () => {
  await db.pool.query(
    'TRUNCATE operation_receipts,request_feedback,rescue_outcomes,notices,fraud_reports,request_history,evidence,assignments,relief_requests RESTART IDENTITY CASCADE'
  );

  // 1. Tạo & xác minh 2 yêu cầu (1 dùng hoàn thành đầy đủ + ảnh sau cứu trợ, 1 dùng hoàn thành 1-chạm BR14)
  const req1Res = await createSampleRequest(citizenToken, { address: '=HYPERLINK("http://evil") Thôn 1, Chương Mỹ' });
  assert.equal(req1Res.statusCode, 201, req1Res.body);
  const req1Id = req1Res.json().requestId as string;

  const req2Res = await createSampleRequest(otherCitizenToken, { urgency: 'Cao', types: ['Thực phẩm'] });
  assert.equal(req2Res.statusCode, 201, req2Res.body);
  const req2Id = req2Res.json().requestId as string;

  for (const reqId of [req1Id, req2Id]) {
    const rev = await send('POST', `/requests/${reqId}/reviews`, reviewerAdminToken, {
      operationId: randomUUID(),
      decision: 'valid',
      reason: 'Hợp lệ',
    }, 1);
    assert.equal(rev.statusCode, 201, rev.body);
  }

  // 2. Đội cứu hộ nhận req1, kiểm tra progress đúng thứ tự (không nhảy cóc accepted -> arrived)
  const act = (id: string, token: string, rev: number, command: unknown) =>
    send('POST', `/dispatch/${id}/actions`, token, { operationId: randomUUID(), revision: rev, command });

  assert.equal((await act(req1Id, rescueToken, 2, { action: 'claim' })).statusCode, 201);
  assert.equal((await act(req1Id, rescueToken, 3, { action: 'progress', progress: 'arrived' })).statusCode, 409);

  // Tiến độ đúng thứ tự: travelling -> arrived (US-081)
  assert.equal((await act(req1Id, rescueToken, 3, { action: 'progress', progress: 'travelling' })).statusCode, 201);
  assert.equal((await act(req1Id, rescueToken, 4, { action: 'progress', progress: 'arrived' })).statusCode, 201);

  // Tải ảnh sau cứu trợ (US-084) bằng tài khoản đội cứu hộ
  const evRes = await uploadMultipartImage(rescueToken, {
    operationId: randomUUID(),
    capturedAt: new Date().toISOString(),
    latitude: 20.881234,
    longitude: 105.612345,
    kind: 'completion',
  });
  assert.equal(evRes.statusCode, 201, evRes.body);
  const compEvId = evRes.json().id as string;
  assert.equal(evRes.json().kind, 'completion');

  // Hoàn thành với kết quả đầy đủ (US-082, 083, 084, 085)
  const completeFull = await act(req1Id, rescueToken, 5, {
    action: 'complete',
    peopleReached: 4,
    deliveredItems: [{ type: 'Nước uống', quantity: 6, unit: 'thùng' }],
    evidenceIds: [compEvId],
    notes: 'Đã đưa 4 người đến điểm tập kết an toàn.',
  });
  assert.equal(completeFull.statusCode, 201, completeFull.body);
  assert.equal(completeFull.json().status, 'completed');

  // 3. Đội cứu hộ xem lịch sử nhiệm vụ (US-088) và kiểm tra che PII sau khi hoàn thành (US-102)
  const histList = await send('GET', '/dispatch?mode=history', rescueToken);
  assert.equal(histList.statusCode, 200, histList.body);
  assert.equal(histList.json().items.length, 1);
  assert.equal(histList.json().items[0].peopleReached, 4);

  const rescueHistDetail = await send('GET', `/dispatch/${req1Id}`, rescueToken);
  assert.equal(rescueHistDetail.statusCode, 200, rescueHistDetail.body);
  assert.equal(rescueHistDetail.json().contact.phone, '[Đã ẩn theo quy định bảo vệ thông tin]');
  assert.equal(rescueHistDetail.json().location.latitude, 20.88);
  assert.equal(rescueHistDetail.json().completionEvidence.length, 1);

  // Đội cứu hộ khác KHÔNG được xem chi tiết hay ảnh hoàn thành của nhiệm vụ không thuộc mình
  assert.equal((await send('GET', `/dispatch/${req1Id}`, rescue2Token)).statusCode, 404);
  assert.equal((await send('GET', `/evidence/${compEvId}`, rescue2Token)).statusCode, 404);

  // 4. Người dân xem kết quả cuối & bằng chứng (US-089, US-090) rồi gửi phản hồi (US-087)
  const citizenDetail = await send('GET', `/requests/${req1Id}`, citizenToken);
  assert.equal(citizenDetail.statusCode, 200, citizenDetail.body);
  assert.equal(citizenDetail.json().outcome.peopleReached, 4);
  assert.equal(citizenDetail.json().completionEvidence.length, 1);

  // Người dân khác không được gửi phản hồi cho yêu cầu của người dân 1
  assert.equal(
    (await send('POST', `/requests/${req1Id}/feedback`, otherCitizenToken, { confirmedReceived: true, rating: 5, comment: 'Tốt' })).statusCode,
    404,
  );

  // Không thể gửi phản hồi trước khi hoàn thành
  assert.equal(
    (await send('POST', `/requests/${req2Id}/feedback`, otherCitizenToken, { confirmedReceived: true, rating: 5, comment: 'Chưa xong' })).statusCode,
    409,
  );

  const fbRes = await send('POST', `/requests/${req1Id}/feedback`, citizenToken, {
    confirmedReceived: true,
    rating: 5,
    comment: 'Cảm ơn đội cứu hộ đã hỗ trợ kịp thời.',
  });
  assert.equal(fbRes.statusCode, 201, fbRes.body);
  const afterFb = await send('GET', `/requests/${req1Id}`, citizenToken);
  assert.equal(afterFb.json().stage, 'completed'); // BR16: không mở lại trạng thái
  assert.equal(afterFb.json().feedback.rating, 5);

  // 5. Hoàn thành trực tiếp từ trạng thái đã nhận (accepted -> complete không cần qua bước trung gian)
  assert.equal((await act(req2Id, rescueToken, 2, { action: 'claim' })).statusCode, 201);
  const oneTap = await act(req2Id, rescueToken, 3, { action: 'complete' });
  assert.equal(oneTap.statusCode, 201, oneTap.body);
  assert.equal(oneTap.json().status, 'completed');
});

test('US-091..094: notification preferences filter notices, needs_info & task change alerts', async () => {
  const reqRes = await createSampleRequest(otherCitizenToken, { address: 'Hòa Bình' });
  assert.equal(reqRes.statusCode, 201, reqRes.body);
  const reqId = reqRes.json().requestId as string;

  // Admin đánh dấu needs_info -> tạo notice needs_info cho người dân (US-092)
  assert.equal(
    (await send('POST', `/requests/${reqId}/reviews`, reviewerAdminToken, {
      operationId: randomUUID(),
      decision: 'needs_info',
      reason: 'Vui lòng bổ sung số điện thoại liên hệ dự phòng.',
    }, 1)).statusCode,
    201,
  );

  // Khi đang bật tùy chọn -> thấy thông báo needs_info
  const noticesBefore = await send('GET', '/notices', otherCitizenToken);
  assert.equal(noticesBefore.statusCode, 200);
  assert.ok(noticesBefore.json().items.some((n: any) => n.category === 'needsInfoAlerts'));

  // Người dân tắt cảnh báo needsInfoAlerts (US-094)
  const updatePref = await send('PUT', '/auth/notification-preferences', otherCitizenToken, {
    requestUpdates: true,
    needsInfoAlerts: false,
    taskChanges: true,
    floodAlerts: true,
  });
  assert.equal(updatePref.statusCode, 200, updatePref.body);
  assert.equal(updatePref.json().needsInfoAlerts, false);

  const noticesFiltered = await send('GET', '/notices', otherCitizenToken);
  assert.ok(!noticesFiltered.json().items.some((n: any) => n.category === 'needsInfoAlerts'));

  // Khôi phục lại mặc định & kiểm tra cảnh báo điều phối nhiệm vụ (US-093)
  await send('PUT', '/auth/notification-preferences', otherCitizenToken, {
    requestUpdates: true,
    needsInfoAlerts: true,
    taskChanges: true,
    floodAlerts: true,
  });
  await send('POST', `/requests/${reqId}/reviews`, reviewerAdminToken, {
    operationId: randomUUID(),
    decision: 'valid',
    reason: '',
  }, 2);
  const assignRes = await send('POST', `/dispatch/${reqId}/actions`, reviewerAdminToken, {
    operationId: randomUUID(),
    revision: 3,
    command: { action: 'assign', teamId: rescue2Id, reason: 'Điều phối khẩn cấp' },
  });
  assert.equal(assignRes.statusCode, 201, assignRes.body);

  const rescueNotices = await send('GET', '/notices', rescue2Token);
  assert.equal(rescueNotices.statusCode, 200);
  assert.ok(rescueNotices.json().items.some((n: any) => n.kind === 'task.assigned'));

  // Trả lại sạch trước bài sau
  await send('POST', `/dispatch/${reqId}/actions`, rescue2Token, {
    operationId: randomUUID(),
    revision: 4,
    command: { action: 'return', reason: 'Hoàn tất kiểm thử thông báo' },
  });
});

test('US-095..100 & US-110: RBAC, permission grants, dashboard, statistics, CSV-injection-safe export, audit & dynamic catalogs', async () => {
  // 1. Kiểm tra phân quyền chặt chẽ (US-095, US-096)
  assert.equal((await send('GET', '/admin/dashboard', citizenToken)).statusCode, 403);
  assert.equal((await send('GET', '/admin/dashboard', rescueToken)).statusCode, 403);
  assert.equal((await send('GET', '/admin/statistics', citizenToken)).statusCode, 403);
  assert.equal((await send('GET', '/admin/reports/export?format=csv', reviewerAdminToken)).statusCode, 403);
  assert.equal((await send('GET', '/admin/audit', reviewerAdminToken)).statusCode, 403);
  assert.equal((await send('PUT', '/admin/catalogs', reviewerAdminToken, { reliefTypes: ['A', 'B'], urgencyLevels: ['Cao'] })).statusCode, 403);
  assert.equal(
    (await send('PUT', `/admin/accounts/${reviewerAdminId}/permissions`, reviewerAdminToken, {
      permissions: ['requests:read'],
      reason: 'Thử vượt quyền',
    })).statusCode,
    403,
  );

  // Chặn tự tước quyền accounts:manage của chính mình
  const stripSelf = await send('PUT', `/admin/accounts/${superAdminId}/permissions`, superAdminToken, {
    permissions: ['requests:read'],
    reason: 'Thử tự tước hết quyền',
  });
  assert.equal(stripSelf.statusCode, 422);
  assert.equal(stripSelf.json().code, 'SELF_DEMOTE_FORBIDDEN');

  // Cấp thêm quyền reports:export và audit:read cho reviewerAdmin -> thành công
  const grantRes = await send('PUT', `/admin/accounts/${reviewerAdminId}/permissions`, superAdminToken, {
    permissions: ['requests:read', 'requests:review', 'reports:export', 'audit:read'],
    reason: 'Bổ sung quyền xem nhật ký và xuất báo cáo',
  });
  assert.equal(grantRes.statusCode, 200, grantRes.body);
  assert.ok(grantRes.json().permissions.includes('reports:export'));

  // Đăng nhập lại để actor có quyền mới trong session nếu cần (session đọc fresh từ DB qua auth!)
  assert.equal((await send('GET', '/admin/audit', reviewerAdminToken)).statusCode, 200);

  // 2. Dashboard & Statistics thật (US-097, US-098)
  const dash = await send('GET', '/admin/dashboard', superAdminToken);
  assert.equal(dash.statusCode, 200, dash.body);
  assert.ok(dash.json().totals.totalRequests >= 2);
  assert.ok(dash.json().totals.completed >= 2);
  assert.ok(Array.isArray(dash.json().byUrgency));
  assert.ok(Array.isArray(dash.json().byArea));

  const stats = await send('GET', '/admin/statistics?days=30', superAdminToken);
  assert.equal(stats.statusCode, 200, stats.body);
  assert.ok(stats.json().totals.completed >= 2);
  assert.ok(stats.json().totals.recordedPeopleReached >= 4);
  assert.ok(stats.json().totals.citizenConfirmedCount >= 1);

  // 3. Xuất báo cáo CSV chống Formula Injection & JSON (US-099)
  const csvRes = await send('GET', '/admin/reports/export?format=csv', reviewerAdminToken);
  assert.equal(csvRes.statusCode, 200);
  assert.match(String(csvRes.headers['content-type']), /text\/csv/);
  assert.ok(csvRes.body.includes(`'=HYPERLINK`), 'CSV must prefix dangerous formula characters with apostrophe');

  const jsonRes = await send('GET', '/admin/reports/export?format=json', reviewerAdminToken);
  assert.equal(jsonRes.statusCode, 200);
  const parsedExport = jsonRes.json();
  assert.ok(parsedExport.count >= 2);

  // 4. Nhật ký hợp nhất có action lọc được (US-100)
  const auditRes = await send('GET', '/admin/audit?action=report.exported', superAdminToken);
  assert.equal(auditRes.statusCode, 200);
  assert.ok(auditRes.json().items.some((i: any) => i.action === 'report.exported'));

  // 5. Danh mục động toàn hệ thống (US-110)
  const updateCat = await send('PUT', '/admin/catalogs', superAdminToken, {
    reliefTypes: ['Sơ tán', 'Thực phẩm', 'Nước uống', 'Thuốc men', 'Cứu hộ', 'Xuồng hơi'],
    urgencyLevels: ['Khẩn cấp', 'Cao', 'Trung bình'],
  });
  assert.equal(updateCat.statusCode, 200, updateCat.body);

  const catRes = await send('GET', '/catalogs', citizenToken);
  assert.equal(catRes.statusCode, 200);
  assert.ok(catRes.json().reliefTypes.includes('Xuồng hơi'));

  // Kiểm thử từ chối loại cứu trợ không nằm trong danh mục động -> 422 VALIDATION_FAILED có fields
  const invalidCatReq = await createSampleRequest(citizenToken, { types: ['Không tồn tại'] });
  assert.equal(invalidCatReq.statusCode, 422);
  assert.equal(invalidCatReq.json().code, 'VALIDATION_FAILED');
  assert.ok(invalidCatReq.json().fields.length > 0);

  // Tạo yêu cầu với loại cứu trợ mới -> thành công
  const validCatReq = await createSampleRequest(citizenToken, { types: ['Xuồng hơi'] });
  assert.equal(validCatReq.statusCode, 201, validCatReq.body);

  // Khôi phục danh mục mặc định sau khi kiểm thử
  await send('PUT', '/admin/catalogs', superAdminToken, {
    reliefTypes: ['Sơ tán', 'Thực phẩm', 'Nước uống', 'Thuốc men', 'Cứu hộ'],
    urgencyLevels: ['Khẩn cấp', 'Cao', 'Trung bình'],
  });
});

test('Rescue hazard photo+GPS report (no manual title) and province-scoped waiting + offline bundle', async () => {
  // 1. Upload ảnh khu vực nguy hiểm (kind='hazard') và tạo cảnh báo chỉ với GPS + ảnh chụp
  const hazEv = await uploadMultipartImage(rescueToken, {
    operationId: randomUUID(),
    capturedAt: new Date().toISOString(),
    latitude: 16.45812,
    longitude: 107.62451,
    kind: 'hazard',
  });
  assert.equal(hazEv.statusCode, 201, hazEv.body);
  assert.equal(hazEv.json().kind, 'hazard');
  const hazardEvId = hazEv.json().id as string;

  const hazRes = await send('POST', '/map/hazards', rescueToken, {
    latitude: 16.45812,
    longitude: 107.62451,
    evidenceIds: [hazardEvId],
  });
  assert.equal(hazRes.statusCode, 201, hazRes.body);
  const hazBody = hazRes.json();
  assert.equal(hazBody.province, 'Thành phố Huế');
  assert.ok((hazBody.title as string).includes('Thành phố Huế'));
  assert.deepEqual(hazBody.evidenceIds, [hazardEvId]);

  // Admin / đội khác có thể xem được ảnh khu vực nguy hiểm
  const imgRead = await app.inject({
    method: 'GET',
    url: `/api/v1/evidence/${hazardEvId}?thumb=1`,
    headers: { authorization: `Bearer ${superAdminToken}` },
  });
  assert.equal(imgRead.statusCode, 200);

  // 2. Tạo đơn tại Huế (đã duyệt), kiểm tra lọc ?province= và offline-bundle?province=
  const hueCitizen = await seedAccount('Người dân Huế', '+84915550088', 'citizen');
  const hueReq = await createSampleRequest(hueCitizen.token, {
    address: 'Xã Thủy Thanh, Thành phố Huế',
    latitude: 16.461,
    longitude: 107.628,
  });
  assert.equal(hueReq.statusCode, 201, hueReq.body);
  const hueReqId = hueReq.json().requestId as string;
  const approveHue = await send('POST', `/requests/${hueReqId}/reviews`, reviewerAdminToken, {
    operationId: randomUUID(),
    decision: 'valid',
    reason: 'Hợp lệ',
  }, 1);
  assert.equal(approveHue.statusCode, 201, approveHue.body);

  const waitingHue = await send(
    'GET',
    `/dispatch?mode=waiting&province=${encodeURIComponent('Thành phố Huế')}`,
    rescueToken,
  );
  assert.equal(waitingHue.statusCode, 200, waitingHue.body);
  assert.ok((waitingHue.json().items as any[]).some(i => i.id === hueReqId));

  const bundleHue = await send(
    'GET',
    `/dispatch/offline-bundle?province=${encodeURIComponent('Thành phố Huế')}`,
    rescueToken,
  );
  assert.equal(bundleHue.statusCode, 200, bundleHue.body);
  const bundleJson = bundleHue.json();
  assert.equal(bundleJson.province, 'Thành phố Huế');
  assert.ok((bundleJson.availableTasks as any[]).some(t => t.id === hueReqId));
  assert.ok((bundleJson.hazards as any[]).some(h => h.id === hazBody.id && h.evidenceIds?.includes(hazardEvId)));
});
