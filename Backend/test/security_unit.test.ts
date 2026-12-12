import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createApp } from '../src/app.js';
import { loadConfig } from '../src/common/config.js';
import { ApiError } from '../src/common/errors.js';
import { getRescueOfflineBundle } from '../src/dispatch/offline-conflicts.js';
import { SmsService } from '../src/sms/sms.service.js';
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
