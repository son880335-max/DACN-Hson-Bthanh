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
const pw = randomBytes(20).toString('base64url');
let superAdminToken: string;
let superAdminId: string;
let readOnlyAdminToken: string;
let citizenToken: string;
let rescueToken: string;

const send = (method: string, url: string, token?: string, payload?: unknown) =>
  app.inject({
    method: method as any,
    url: '/api/v1' + url,
    payload: payload as any,
    headers: token ? { authorization: 'Bearer ' + token } : {},
  });

async function seedUser(
  name: string,
  phone: string | null,
  email: string | null,
  role: 'citizen' | 'rescue' | 'admin',
  permissions: string[] = [],
) {
  const id = randomUUID();
  await db.pool.query(
    `INSERT INTO accounts(id,phone,email,display_name,password_hash,role,permissions,phone_verified_at,team_approved,is_test_account,consent_version,consented_at)
     VALUES($1,$2,$3,$4,$5,$6,$7,clock_timestamp(),$8,true,'2026.1',clock_timestamp())`,
    [id, phone, email, name, await hash(pw, passwordOptions), role, permissions, role === 'rescue'],
  );
  const loginRes = await send('POST', '/auth/login', undefined, {
    identifier: email ?? phone,
    password: pw,
  });
  assert.equal(loginRes.statusCode, 201, loginRes.body);
  return { id, token: loginRes.json().token as string };
}

before(async () => {
  postgres = await startTestPostgres();
  db = createDatabase(postgres.url);
  await db.migrate();
  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: postgres.url,
    LOGIN_ATTEMPTS_PER_MINUTE: '1000',
    MEDIA_DIRECTORY: await mkdtemp(join(tmpdir(), 'dacn-admin-prov-test-')),
  });
  app = await createApp(config, db);

  await db.pool.query(
    'TRUNCATE admin_audit, offline_conflict_logs, sms_messages, fraud_reports, notices, request_history, assignments, evidence, relief_requests, team_documents, rescue_teams, sessions, accounts RESTART IDENTITY CASCADE'
  );

  const superAdm = await seedUser(
    'Quản trị tối cao',
    null,
    'root.admin@example.org',
    'admin',
    [...ADMIN_PERMISSIONS],
  );
  superAdminToken = superAdm.token;
  superAdminId = superAdm.id;

  const limitedAdm = await seedUser(
    'Quản trị viên đọc',
    '+84912000881',
    'viewer.admin@example.org',
    'admin',
    ['requests:read'],
  );
  readOnlyAdminToken = limitedAdm.token;

  citizenToken = (await seedUser('Người dân test', '+84912000882', null, 'citizen')).token;
  rescueToken = (await seedUser('Đội cứu hộ test', '+84912000883', null, 'rescue')).token;
});

after(async () => {
  await app?.close();
  await db?.pool.end();
  await postgres?.stop();
});

test('Email login supports identifier/email, rejects wrong password, and protects against brute force', async () => {
  const okEmail = await send('POST', '/auth/login', undefined, {
    email: 'ROOT.ADMIN@EXAMPLE.ORG',
    password: pw,
  });
  assert.equal(okEmail.statusCode, 201);
  assert.equal(okEmail.json().account.email, 'root.admin@example.org');
  assert.equal(okEmail.json().account.phone, null);

  for (let i = 0; i < 5; i++) {
    const bad = await send('POST', '/auth/login', undefined, {
      identifier: 'root.admin@example.org',
      password: 'WrongPassword123!',
    });
    assert.equal(bad.statusCode, 401);
    assert.equal(bad.json().code, 'INVALID_CREDENTIALS');
  }

  const throttled = await send('POST', '/auth/login', undefined, {
    identifier: 'root.admin@example.org',
    password: pw,
  });
  assert.equal(throttled.statusCode, 429);
  assert.equal(throttled.json().code, 'RATE_LIMITED');
});

test('POST /admin/accounts enforces RBAC, field validation, and never exposes reset-password', async () => {
  const newPass = 'StrongAdmin@2026!';

  for (const token of [citizenToken, rescueToken, readOnlyAdminToken]) {
    const forbidden = await send('POST', '/admin/accounts', token, {
      role: 'citizen',
      displayName: 'Test No Perm',
      phone: '+84912000884',
      password: newPass,
    });
    assert.equal(forbidden.statusCode, 403);
  }

  const citizenNoPhone = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'citizen',
    displayName: 'Citizen Email Only',
    email: 'citizen.only@example.org',
    password: newPass,
  });
  assert.equal(citizenNoPhone.statusCode, 422);
  assert.equal(citizenNoPhone.json().code, 'PHONE_REQUIRED');

  const rescueNoTeam = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'rescue',
    displayName: 'Rescue No Team',
    phone: '+84912000885',
    password: newPass,
  });
  assert.equal(rescueNoTeam.statusCode, 422);
  assert.equal(rescueNoTeam.json().code, 'TEAM_INFO_REQUIRED');

  const citizenWithPerms = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'citizen',
    displayName: 'Citizen Bad Perms',
    phone: '+84912000885',
    password: newPass,
    permissions: ['requests:read'],
  });
  assert.equal(citizenWithPerms.statusCode, 422);
  assert.equal(citizenWithPerms.json().code, 'INVALID_PERMISSIONS');

  const emailAsPass = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'admin',
    displayName: 'Weak Pass Admin',
    email: 'weak.admin@example.org',
    password: 'weak.admin@example.org',
    permissions: ['requests:read'],
  });
  assert.equal(emailAsPass.statusCode, 422);
  assert.equal(emailAsPass.json().code, 'WEAK_PASSWORD');

  const noResetEndpoint = await send('POST', `/admin/accounts/${superAdminId}/reset-password`, superAdminToken, {
    password: newPass,
  });
  assert.equal(noResetEndpoint.statusCode, 404);
});

test('Admin can provision email-only admin, rescue team, and citizen accounts with duplicate & deletion safety', async () => {
  const adminPw = 'ProvisionedAdmin#2026';
  const updatedPw = 'RotatedAdmin#2026';

  const createAdmin = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'admin',
    displayName: 'Điều phối viên 01',
    email: 'Coordinator.One@Example.Org',
    password: adminPw,
    permissions: ['requests:read', 'requests:review', 'teams:manage'],
    reason: 'Cấp tài khoản điều phối trực ban',
  });
  assert.equal(createAdmin.statusCode, 201, createAdmin.body);
  const createdAdmin = createAdmin.json();
  assert.equal(createdAdmin.email, 'coordinator.one@example.org');
  assert.equal(createdAdmin.phone, null);
  assert.equal(createdAdmin.verified, true);
  assert.equal((createdAdmin as any).password_hash, undefined);

  const dupEmail = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'admin',
    displayName: 'Trùng Email',
    email: 'COORDINATOR.ONE@example.org',
    password: adminPw,
    permissions: ['requests:read'],
  });
  assert.equal(dupEmail.statusCode, 409);
  assert.equal(dupEmail.json().code, 'EMAIL_EXISTS');

  const adminLogin = await send('POST', '/auth/login', undefined, {
    identifier: 'coordinator.one@example.org',
    password: adminPw,
  });
  assert.equal(adminLogin.statusCode, 201, adminLogin.body);
  const newAdminToken = adminLogin.json().token as string;

  // Password change works smoothly even when phone is NULL
  const chgPw = await send('PUT', '/auth/password', newAdminToken, {
    currentPassword: adminPw,
    newPassword: updatedPw,
  });
  assert.equal(chgPw.statusCode, 200, chgPw.body);

  const relogin = await send('POST', '/auth/login', undefined, {
    identifier: 'coordinator.one@example.org',
    password: updatedPw,
  });
  assert.equal(relogin.statusCode, 201);
  const newAdminToken2 = relogin.json().token as string;

  // Search accounts by email works
  const searchRes = await send('GET', '/admin/accounts?search=coordinator.one', superAdminToken);
  assert.equal(searchRes.statusCode, 200);
  assert.equal(searchRes.json().items.length, 1);
  assert.equal(searchRes.json().items[0].email, 'coordinator.one@example.org');

  // Provision pre-approved rescue team
  const rescuePw = 'RescueTeam#2026';
  const createRescue = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'rescue',
    displayName: 'Đội Ca Nô 09',
    phone: '0987654321',
    email: 'cano09@example.org',
    password: rescuePw,
    team: {
      province: 'Thành phố Hà Nội',
      communes: ['Ba Đình', 'Hoàn Kiếm'],
      memberCount: 12,
      vehicles: '2 xuồng máy',
      approved: true,
    },
  });
  assert.equal(createRescue.statusCode, 201, createRescue.body);
  assert.equal(createRescue.json().teamApproved, true);
  assert.equal(createRescue.json().teamStatus, 'approved');

  const rescueLogin = await send('POST', '/auth/login', undefined, {
    phone: '0987654321',
    password: rescuePw,
  });
  assert.equal(rescueLogin.statusCode, 201, rescueLogin.body);
  const rToken = rescueLogin.json().token as string;
  const myTeamRes = await send('GET', '/teams/me', rToken);
  assert.equal(myTeamRes.statusCode, 200);
  assert.equal(myTeamRes.json().status, 'approved');
  assert.equal(myTeamRes.json().province, 'Thành phố Hà Nội');
  const dispatchRes = await send('GET', '/dispatch?mode=waiting', rToken);
  assert.equal(dispatchRes.statusCode, 200);

  // Deleting email-only admin clears email and frees it cleanly
  const delAdmin = await send('DELETE', '/auth/account', newAdminToken2, {
    password: updatedPw,
    confirmed: true,
  });
  assert.equal(delAdmin.statusCode, 200, delAdmin.body);

  const recreateSameEmail = await send('POST', '/admin/accounts', superAdminToken, {
    role: 'admin',
    displayName: 'Điều phối viên tái cấp',
    email: 'coordinator.one@example.org',
    password: adminPw,
    permissions: ['requests:read'],
  });
  assert.equal(recreateSameEmail.statusCode, 201, recreateSameEmail.body);
});
