import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash, createHmac, randomUUID } from 'node:crypto';
import { mkdtemp } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Readable } from 'node:stream';
import { hash } from '@node-rs/argon2';
import { createApp } from '../src/app.js';
import { AuthService, passwordOptions } from '../src/auth/auth.service.js';
import { loadConfig } from '../src/common/config.js';
import { ApiError } from '../src/common/errors.js';
import { FCM_MULTICAST_BATCH_SIZE, PushService } from '../src/common/push.service.js';
import { getRescueOfflineBundle } from '../src/dispatch/offline-conflicts.js';
import { MAX_TEAM_DOCUMENT_BYTES, S3ObjectStorage } from '../src/evidence/storage.js';
import { AndroidSmsGatewayClient } from '../src/sms/sms-gateway.client.js';
import { SmsService, verifyCapcom6Signature } from '../src/sms/sms.service.js';
import { assertPublicDestination, isPrivateOrReservedIp } from '../src/sms/ssrf-guard.js';
import { TeamsService } from '../src/teams/teams.service.js';

function createMockDb(queryImpl: (sql: string, params?: any[]) => Promise<any>) {
  return {
    pool: { query: queryImpl },
    transaction: async (fn: (sql: any) => Promise<any>) => fn({ query: queryImpl }),
  } as any;
}

test('GET /api/v1/public/map/overview requires no auth, returns 0 PII, filters hazards, and rate limits at 60 req/min', async () => {
  const queries: Array<{ sql: string; params: any[] }> = [];
  const mockDb = createMockDb(async (sql, params = []) => {
    queries.push({ sql, params });
    if (sql.includes('FROM flood_hazards')) {
      return {
        rows: [
          {
            id: 'hz-1',
            kind: 'flood_zone',
            severity: 'danger',
            title: 'Ngập sâu Cầu Giấy',
            description: 'Nước ngập 1.2m',
            province: 'Thành phố Hà Nội',
            latitude: 21.03,
            longitude: 105.79,
            radius_metres: 500,
            active: true,
            created_at: '2026-12-06T00:00:00Z',
            updated_at: '2026-12-06T00:00:00Z',
            deactivated_at: null,
          },
        ],
      };
    }
    return { rows: [] };
  });

  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db',
    MEDIA_DIRECTORY: await mkdtemp(join(tmpdir(), 'dacn-sec-unit-')),
  });
  const app = await createApp(config, mockDb);

  try {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/public/map/overview?severity=danger&province=',
    });
    assert.equal(res.statusCode, 200, res.body);
    const body = res.json();
    assert.deepEqual(body.heatPoints, []);
    assert.equal(body.myRequest, null);
    assert.equal(body.hazards.length, 1);
    assert.equal(body.hazards[0].title, 'Ngập sâu Cầu Giấy');
    assert.ok(body.generatedAt);
    assert.equal(
      queries.some(q => q.sql.includes('FROM relief_requests')),
      false,
      'Public overview must never query relief_requests',
    );

    // Requests 2..60 succeed, 61st in same minute returns 429 RATE_LIMITED
    for (let i = 2; i <= 60; i++) {
      const ok = await app.inject({ method: 'GET', url: '/api/v1/public/map/overview' });
      assert.equal(ok.statusCode, 200, `Request #${i} should pass`);
    }
    const limited = await app.inject({ method: 'GET', url: '/api/v1/public/map/overview' });
    assert.equal(limited.statusCode, 429);
    assert.equal(limited.json().code, 'RATE_LIMITED');
    assert.ok(limited.headers['retry-after']);
  } finally {
    await app.close();
  }
});

test('app.ts IP rate-limit hook throttles /auth/recovery, /auth/otp/resend, /auth/verify, and /auth/recovery/confirm', async () => {
  const mockDb = createMockDb(async () => ({ rows: [], rowCount: 0 }));
  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db',
    LOGIN_ATTEMPTS_PER_MINUTE: '2',
    MEDIA_DIRECTORY: await mkdtemp(join(tmpdir(), 'dacn-auth-rl-')),
  });
  const app = await createApp(config, mockDb);

  try {
    // 2 requests total from same IP across auth routes are allowed to reach handlers, 3rd+ is blocked by onRequest IP hook
    const r1 = await app.inject({ method: 'POST', url: '/api/v1/auth/recovery', payload: { phone: '0912345678' } });
    assert.notEqual(r1.statusCode, 429);

    const r2 = await app.inject({ method: 'POST', url: '/api/v1/auth/otp/resend', payload: { phone: '0912345678', purpose: 'register' } });
    assert.notEqual(r2.statusCode, 429);

    for (const route of ['/api/v1/auth/verify', '/api/v1/auth/recovery/confirm', '/api/v1/auth/recovery', '/api/v1/auth/otp/resend']) {
      const blocked = await app.inject({ method: 'POST', url: route, payload: {} });
      assert.equal(blocked.statusCode, 429, `${route} must be IP rate-limited`);
      assert.equal(blocked.json().code, 'RATE_LIMITED');
      assert.ok(blocked.headers['retry-after']);
    }
  } finally {
    await app.close();
  }
});

test('SmsService uses timingSafeEqual for SMS_WEBHOOK_SECRET and rejects missing/wrong/length-mismatched secrets', async () => {
  const mockDb = createMockDb(async sql => {
    if (sql.includes("key='sms_settings'")) {
      return {
        rows: [{
          value: { maxPerHour: 3, maxPerDay: 10, requirePin: true, gatewayPhone: '0900', webhookEnabled: true },
        }],
      };
    }
    if (sql.includes('FROM sms_messages')) {
      return { rows: [{ h: 0, d: 0 }] };
    }
    if (sql.includes('FROM accounts WHERE phone=$1')) {
      return { rows: [] };
    }
    return { rows: [] };
  });

  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db',
    SMS_WEBHOOK_MODE: 'webhook',
    SMS_WEBHOOK_SECRET: 'super-secret-webhook-token-123456',
  });
  const sms = new SmsService(mockDb, config);

  for (const badSecret of [undefined, '', 'short', 'super-secret-webhook-token-123457']) {
    await assert.rejects(
      () => sms.handleInboundWebhook({ from: '+84912345678', text: 'CUUTRO 1234 KC 2 SO TAN | Dia chi' }, badSecret),
      (err: any) => {
        assert.ok(err instanceof ApiError);
        assert.equal(err.status, 401);
        assert.equal(err.code, 'INVALID_WEBHOOK_SECRET');
        return true;
      },
    );
  }

  const validCall = await sms.handleInboundWebhook(
    { from: '+84912345678', text: 'CUUTRO 1234 KC 2 SO TAN | Dia chi' },
    'super-secret-webhook-token-123456',
  );
  assert.equal(validCall.errorCode, 'PHONE_NOT_VERIFIED');
});

test('TeamsService.listTeams masks leaderIdNumber while getTeamDetail and getMyTeam return full CCCD', async () => {
  const sampleRow = {
    account_id: '11111111-1111-4111-8111-111111111111',
    team_name: 'Đội Cứu Hộ Sông Bùi',
    leader_name: 'Nguyễn Văn Hùng',
    leader_id_number: '001092004882',
    contact_phone: '+84912345678',
    province: 'Thành phố Hà Nội',
    communes: ['Xã Nam Phương Tiến'],
    member_count: 8,
    vehicles: '02 xuồng',
    supplies: '20 áo phao',
    capabilities: 'Sơ tán',
    status: 'approved',
    review_reason: '',
    reviewed_at: null,
    created_at: '2026-12-06T00:00:00Z',
    updated_at: '2026-12-06T00:00:00Z',
    phone_verified_at: '2026-12-06T00:00:00Z',
    locked_at: null,
    document_count: 1,
  };

  const mockDb = createMockDb(async sql => {
    if (sql.includes('FROM rescue_teams t')) return { rows: [sampleRow] };
    if (sql.includes('FROM rescue_teams WHERE account_id=$1')) return { rows: [sampleRow] };
    if (sql.includes('FROM team_documents')) return { rows: [] };
    return { rows: [] };
  });
  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db',
  });
  const teams = new TeamsService(mockDb, {} as any, {} as any, config);

  const adminActor: any = { id: 'admin-1', role: 'admin', permissions: ['requests:read'] };
  const rescueActor: any = { id: sampleRow.account_id, role: 'rescue', permissions: [], teamApproved: true };

  const listed = await teams.listTeams(adminActor);
  assert.equal(listed.items[0]?.leaderIdNumber, '********4882');

  const detail = await teams.getTeamDetail(adminActor, sampleRow.account_id);
  assert.equal(detail.leaderIdNumber, '001092004882');

  const mine = await teams.getMyTeam(rescueActor);
  assert.equal(mine.leaderIdNumber, '001092004882');
});

test('getRescueOfflineBundle query excludes invalid/completed/cancelled tasks and maps isEmergency & legalBasis', async () => {
  const executed: string[] = [];
  const mockDb = createMockDb(async sql => {
    executed.push(sql);
    if (sql.includes('FROM relief_requests r')) {
      return {
        rows: [{
          id: 'req-sos-1',
          owner_id: 'cit-1',
          revision: 2,
          stage: 'accepted',
          verification: 'valid',
          data: { people: 3, types: ['Cứu hộ'], urgency: 'Khẩn cấp', address: 'Thôn 1' },
          is_emergency: true,
          legal_basis: 'vital_interest',
          latitude: 20.88,
          longitude: 105.62,
          created_at: '2026-12-06T00:00:00Z',
          updated_at: '2026-12-06T00:00:00Z',
          owner_name: 'Anh A',
          phone: '+84912345678',
          status: 'accepted',
        }],
      };
    }
    return { rows: [] };
  });

  const rescueActor: any = { id: 'rescue-1', role: 'rescue', permissions: [], teamApproved: true };
  const bundle = await getRescueOfflineBundle(mockDb, rescueActor);
  assert.ok(executed[0]?.includes("r.stage = 'accepted'"));
  assert.ok(executed[0]?.includes("r.verification <> 'invalid'"));
  assert.ok(executed[0]?.includes('a.ended_at IS NULL'));
  assert.equal(bundle.tasks.length, 1);
  assert.equal(bundle.tasks[0]?.isEmergency, true);
  assert.equal(bundle.tasks[0]?.legalBasis, 'vital_interest');
});

test('SSRF guard blocks private/link-local IPs, DNS rebinding, and enforces redirect:error on SMS Gateway client', async () => {
  for (const ip of [
    '127.0.0.1',
    '10.0.0.1',
    '172.16.0.5',
    '192.168.1.10',
    '169.254.169.254',
    '100.64.0.1',
    '::1',
    'fc00::1',
    'fd12:3456::1',
    'fe80::1',
    '::ffff:127.0.0.1',
    '::ffff:7f00:1',
  ]) {
    assert.equal(isPrivateOrReservedIp(ip), true, `Must block private/reserved IP ${ip}`);
  }
  assert.equal(isPrivateOrReservedIp('1.1.1.1'), false);
  assert.equal(isPrivateOrReservedIp('2606:4700:4700::1111'), false);

  await assert.rejects(
    () =>
      assertPublicDestination('https://rebind.example.com/v1/messages', async () => [
        { address: '1.1.1.1', family: 4 },
        { address: '169.254.169.254', family: 4 },
      ]),
    (err: unknown) => err instanceof ApiError && err.status === 422 && err.code === 'INVALID_GATEWAY_URL',
  );

  await assertPublicDestination('https://api.sms-gate.app/3rdparty/v1/messages', async () => [
    { address: '104.21.1.1', family: 4 },
  ]);

  let fetchCalled = false;
  const blockedClient = new AndroidSmsGatewayClient({
    apiUrl: 'https://rebind.example.com/3rdparty/v1/messages',
    username: 'u',
    password: 'p',
    enforcePublicHost: true,
    dnsLookupImpl: async () => [{ address: '127.0.0.1', family: 4 }],
    fetchImpl: async () => {
      fetchCalled = true;
      return new Response('{}', { status: 202 });
    },
  });
  await assert.rejects(
    () => blockedClient.sendSms('+84912345678', 'test'),
    (err: unknown) => err instanceof ApiError && err.code === 'INVALID_GATEWAY_URL',
  );
  assert.equal(fetchCalled, false, 'Must block before invoking fetch on DNS rebinding');

  let capturedRedirect: RequestRedirect | undefined;
  const okClient = new AndroidSmsGatewayClient({
    apiUrl: 'https://api.sms-gate.app/3rdparty/v1/messages',
    username: 'u',
    password: 'p',
    enforcePublicHost: true,
    dnsLookupImpl: async () => [{ address: '104.21.1.1', family: 4 }],
    fetchImpl: async (_url, init) => {
      capturedRedirect = init?.redirect;
      return new Response('{}', { status: 202 });
    },
  });
  await okClient.sendSms('+84912345678', 'test');
  assert.equal(capturedRedirect, 'error', 'Must always disable HTTP redirects');
});

test('S3ObjectStorage.putDocumentStream streams from temp file without buffering full file into RAM', async () => {
  assert.equal(MAX_TEAM_DOCUMENT_BYTES, 15 * 1024 * 1024);
  const pdfPayload = Buffer.concat([Buffer.from('%PDF-1.7\n'), Buffer.alloc(64 * 1024, 0x41)]);
  const expectedShaHex = createHash('sha256').update(pdfPayload).digest('hex');
  const expectedShaB64 = createHash('sha256').update(pdfPayload).digest('base64');

  let receivedBodyIsStream = false;
  let receivedContentLength = 0;
  let receivedChecksum = '';
  let receivedBytes = Buffer.alloc(0);

  const mockS3Client: any = {
    send: async (cmd: any) => {
      const input = cmd.input;
      receivedBodyIsStream = input.Body instanceof Readable && !Buffer.isBuffer(input.Body);
      receivedContentLength = input.ContentLength;
      receivedChecksum = input.ChecksumSHA256;
      const chunks: Buffer[] = [];
      for await (const chunk of input.Body as Readable) {
        chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
      }
      receivedBytes = Buffer.concat(chunks);
      return {};
    },
  };

  const storage = new S3ObjectStorage(mockS3Client, 'cuutro-media');
  const docId = randomUUID();
  const res = await storage.putDocumentStream(docId, Readable.from([pdfPayload.subarray(0, 16), pdfPayload.subarray(16)]));
  assert.equal(receivedBodyIsStream, true, 'PutObjectCommand Body must be a Readable stream, not a Buffer');
  assert.equal(receivedContentLength, pdfPayload.length);
  assert.equal(receivedChecksum, expectedShaB64);
  assert.equal(receivedBytes.length, pdfPayload.length);
  assert.equal(res.sha256, expectedShaHex);
  assert.equal(res.ext, 'pdf');
  assert.equal(res.storageKey, `docs/${docId}.pdf`);

  await assert.rejects(
    () => storage.putDocumentStream(randomUUID(), Readable.from([Buffer.from('not-a-valid-file-header')])),
    (err: unknown) => err instanceof ApiError && err.status === 422 && err.code === 'UNSUPPORTED_DOCUMENT_FORMAT',
  );

  await assert.rejects(
    () => storage.putDocumentStream(randomUUID(), Readable.from([Buffer.from('%PDF-1.7\n'), Buffer.alloc(2048, 0x42)]), 1024),
    (err: unknown) => err instanceof ApiError && err.status === 413 && err.code === 'DOCUMENT_TOO_LARGE',
  );
});

test('PushService.notifyAccounts eliminates N+1 queries, batches FCM multicast by 500, and cleans dead tokens in one DELETE', async () => {
  const selectCalls: string[] = [];
  const deleteCalls: Array<{ sql: string; tokens: string[] }> = [];
  const accountIds = Array.from({ length: 1200 }, (_, i) => `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`);

  const mockDb = createMockDb(async (sql, params = []) => {
    if (sql.includes('FROM device_push_tokens t')) {
      selectCalls.push(sql);
      return {
        rows: accountIds.map((id, idx) => ({
          token: `tok-${idx}`,
          // Disable floodAlerts for 50 accounts
          notification_preferences: idx < 50 ? { floodAlerts: false } : { floodAlerts: true },
        })),
      };
    }
    if (sql.includes('DELETE FROM device_push_tokens')) {
      deleteCalls.push({ sql, tokens: params[0] });
      return { rowCount: params[0].length };
    }
    return { rows: [] };
  });

  const batchSizes: number[] = [];
  const push = new PushService(
    mockDb,
    loadConfig({ NODE_ENV: 'test', DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db' }),
    {
      sendEachForMulticast: async msg => {
        batchSizes.push(msg.tokens.length);
        return {
          responses: msg.tokens.map(tok =>
            tok === 'tok-50' || tok === 'tok-999'
              ? { success: false, error: { code: 'messaging/registration-token-not-registered' } }
              : { success: true },
          ),
        };
      },
    },
  );

  await push.notifyAccounts(accountIds, {
    title: 'Cảnh báo lũ',
    body: 'Nước dâng cao',
    kind: 'flood_alert',
    category: 'floodAlerts',
  });

  assert.equal(selectCalls.length, 1, 'Must fetch all tokens and preferences in 1 JOIN query instead of N+1');
  assert.deepEqual(batchSizes, [FCM_MULTICAST_BATCH_SIZE, FCM_MULTICAST_BATCH_SIZE, 150]);
  assert.equal(deleteCalls.length, 1, 'Must delete dead tokens in a single batched DELETE');
  assert.deepEqual(deleteCalls[0]?.tokens.sort(), ['tok-50', 'tok-999']);
});

test('SMS webhook rejects stale timestamps (>5 min), blocks replay events, and disables static secret in production by default', async () => {
  const secret = 'prod-webhook-hmac-signing-secret-123456';
  const payloadObj = {
    event: 'sms:received',
    id: 'evt-replay-1',
    payload: {
      messageId: 'm-replay-1',
      phoneNumber: '+84912345678',
      message: 'CUUTRO KC 2 SO TAN | Dia chi',
    },
  };
  const rawBody = JSON.stringify(payloadObj);
  const nowSec = Math.floor(Date.now() / 1000);
  const staleTs = String(nowSec - 305);
  const staleSig = createHmac('sha256', secret).update(`${rawBody}${staleTs}`).digest('hex');
  assert.equal(verifyCapcom6Signature(rawBody, staleSig, staleTs, secret), false, 'Must reject timestamp older than 5 minutes');

  const futureTs = String(nowSec + 305);
  const futureSig = createHmac('sha256', secret).update(`${rawBody}${futureTs}`).digest('hex');
  assert.equal(verifyCapcom6Signature(rawBody, futureSig, futureTs, secret), false, 'Must reject timestamp >5 minutes in future');

  const freshTs = String(nowSec);
  const freshSig = createHmac('sha256', secret).update(`${rawBody}${freshTs}`).digest('hex');
  assert.equal(verifyCapcom6Signature(rawBody, freshSig, freshTs, secret), true);

  const mockDb = createMockDb(async sql => {
    if (sql.includes("key='sms_settings'")) {
      return { rows: [{ value: { maxPerHour: 3, maxPerDay: 10, requirePin: false, gatewayPhone: '0900', webhookEnabled: true } }] };
    }
    if (sql.includes('FROM sms_messages')) return { rows: [{ h: 0, d: 0 }] };
    if (sql.includes('FROM accounts WHERE phone=$1')) return { rows: [] };
    return { rows: [] };
  });

  const prodConfig = loadConfig({
    NODE_ENV: 'production',
    DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db?sslmode=require',
    SMS_WEBHOOK_MODE: 'webhook',
    SMS_WEBHOOK_SECRET: secret,
  });
  const sms = new SmsService(mockDb, prodConfig);

  // Static secret header rejected in production by default
  await assert.rejects(
    () => sms.handleInboundWebhook(payloadObj, { secret }),
    (err: unknown) => err instanceof ApiError && err.status === 401 && err.code === 'INVALID_WEBHOOK_SECRET',
  );

  // Valid fresh HMAC accepted once
  const first = await sms.handleInboundWebhook(payloadObj, {
    rawBody,
    signature: freshSig,
    timestamp: freshTs,
  });
  assert.equal(first.errorCode, 'PHONE_NOT_VERIFIED');

  // Replaying same event/signature must be rejected with 409
  await assert.rejects(
    () => sms.handleInboundWebhook(payloadObj, { rawBody, signature: freshSig, timestamp: freshTs }),
    (err: unknown) => err instanceof ApiError && err.status === 409 && err.code === 'WEBHOOK_REPLAY_DETECTED',
  );
});

test('AuthService issues shorter session lifetime (4h) for admin compared to citizen (12h)', async () => {
  const pwHash = await hash('StrongAdminPass!2026', passwordOptions);
  const insertedExpiries: Date[] = [];
  const mockDb = createMockDb(async (sql, params = []) => {
    if (sql.includes('FROM accounts WHERE LOWER(email)=$1')) {
      return {
        rows: [{
          id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          phone: null,
          email: 'admin@example.com',
          display_name: 'Admin',
          password_hash: pwHash,
          role: 'admin',
          permissions: ['requests:read'],
          phone_verified_at: new Date(),
          locked_at: null,
          deleted_at: null,
          team_approved: false,
          is_test_account: false,
        }],
      };
    }
    if (sql.includes('FROM accounts WHERE phone=$1')) {
      return {
        rows: [{
          id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
          phone: '+84912345678',
          email: null,
          display_name: 'Citizen',
          password_hash: pwHash,
          role: 'citizen',
          permissions: [],
          phone_verified_at: new Date(),
          locked_at: null,
          deleted_at: null,
          team_approved: false,
          is_test_account: false,
        }],
      };
    }
    if (sql.includes('INSERT INTO sessions')) {
      insertedExpiries.push(params[2]);
      return { rowCount: 1 };
    }
    return { rows: [] };
  });

  const cfg = loadConfig({ NODE_ENV: 'test', DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db' });
  const auth = new AuthService(mockDb, cfg);
  const now = Date.now();
  const adminLogin = await auth.login({ email: 'admin@example.com', password: 'StrongAdminPass!2026' });
  const citizenLogin = await auth.login({ phone: '+84912345678', password: 'StrongAdminPass!2026' });

  const adminHours = (new Date(adminLogin.expiresAt).getTime() - now) / 3600_000;
  const citizenHours = (new Date(citizenLogin.expiresAt).getTime() - now) / 3600_000;
  assert.ok(adminHours > 3.9 && adminHours <= 4.1, `Admin session should be ~4h, got ${adminHours}`);
  assert.ok(citizenHours > 11.9 && citizenHours <= 12.1, `Citizen session should be ~12h, got ${citizenHours}`);
  assert.equal(insertedExpiries.length, 2);
});
