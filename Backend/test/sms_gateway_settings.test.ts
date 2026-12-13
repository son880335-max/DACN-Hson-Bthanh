import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { createCipheriv, createHash, randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { hash } from '@node-rs/argon2';
import { createApp } from '../src/app.js';
import { ADMIN_PERMISSIONS, passwordOptions } from '../src/auth/auth.service.js';
import { loadConfig } from '../src/common/config.js';
import { createDatabase, Database } from '../src/common/database.js';
import { decryptSecret, encryptSecret } from '../src/common/secret-box.js';
import { startTestPostgres } from './postgres.js';

let app: Awaited<ReturnType<typeof createApp>>;
let db: Database;
let postgres: Awaited<ReturnType<typeof startTestPostgres>>;
const pw = randomBytes(20).toString('base64url');
let adminToken: string;
let citizenToken: string;

const send = (method: string, url: string, token?: string, payload?: unknown) =>
  app.inject({
    method: method as any,
    url: '/api/v1' + url,
    payload: payload as any,
    headers: token ? { authorization: 'Bearer ' + token } : {},
  });

async function seedAccount(
  name: string,
  phone: string | null,
  email: string | null,
  role: 'citizen' | 'admin',
  permissions: string[] = [],
) {
  const id = randomUUID();
  await db.pool.query(
    `INSERT INTO accounts(id,phone,email,display_name,password_hash,role,permissions,phone_verified_at,team_approved,is_test_account,consent_version,consented_at)
     VALUES($1,$2,$3,$4,$5,$6,$7,clock_timestamp(),false,true,'2026.1',clock_timestamp())`,
    [id, phone, email, name, await hash(pw, passwordOptions), role, permissions],
  );
  const res = await send('POST', '/auth/login', undefined, {
    identifier: email ?? phone,
    password: pw,
  });
  assert.equal(res.statusCode, 201, res.body);
  return res.json().token as string;
}

const testGatewayPassword = randomBytes(16).toString('base64url');
const testUserPassword = `Aa1!${randomBytes(12).toString('base64url')}`;
const testEncryptionKey = randomBytes(24).toString('base64url');

before(async () => {
  postgres = await startTestPostgres();
  db = createDatabase(postgres.url);
  await db.migrate();
  const media = await mkdtemp(join(tmpdir(), 'dacn-sms-cfg-'));
  const cfg = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: postgres.url,
    MEDIA_DIRECTORY: media,
    OTP_SENDER_MODE: 'none',
    SETTINGS_ENCRYPTION_KEY: testEncryptionKey,
  });
  app = await createApp(cfg, db);
  adminToken = await seedAccount('Admin SMS', null, 'admin.sms@example.com', 'admin', [...ADMIN_PERMISSIONS]);
  citizenToken = await seedAccount('Citizen SMS', '+84912340001', null, 'citizen');
});

after(async () => {
  await app?.close();
  await db?.pool.end();
  await postgres?.stop();
});

test('secret-box encrypts with HKDF v2 AES-256-GCM and remains backward compatible with legacy v1 ciphertexts', () => {
  const secretVal = randomBytes(12).toString('base64url');
  const keyMat = randomBytes(16).toString('base64url');
  const otherKey = randomBytes(16).toString('base64url');
  const ct = encryptSecret(secretVal, keyMat);
  assert.ok(ct.startsWith('v2:'));
  assert.ok(!ct.includes(secretVal));
  assert.equal(decryptSecret(ct, keyMat), secretVal);
  assert.equal(decryptSecret(ct, otherKey), '');

  // Backward compatibility: legacy v1 format (SHA-256 direct key)
  const iv = randomBytes(12);
  const legacyKey = createHash('sha256').update(keyMat, 'utf8').digest();
  const cipher = createCipheriv('aes-256-gcm', legacyKey, iv);
  const enc = Buffer.concat([cipher.update(secretVal, 'utf8'), cipher.final()]);
  const legacyPayload = `v1:${iv.toString('base64')}:${cipher.getAuthTag().toString('base64')}:${enc.toString('base64')}`;
  assert.equal(decryptSecret(legacyPayload, keyMat), secretVal);
});

test('Dynamic SMS Cloud Server & SIM config: encrypted storage, no secret leak, live OTP & test SMS', async () => {
  const regDisabled = await send('POST', '/auth/register', undefined, {
    phone: '0981112233',
    displayName: 'Người dân test 1',
    password: testUserPassword,
  });
  assert.equal(regDisabled.statusCode, 503);
  assert.equal(regDisabled.json().code, 'SMS_PROVIDER_NOT_CONFIGURED');

  // Ensure no orphan account was inserted when OTP provider is off
  const orphan = await db.pool.query("SELECT id FROM accounts WHERE phone='+84981112233'");
  assert.equal(orphan.rowCount, 0);

  // Reject embedded credentials in URL
  const badUrlRes = await send('PUT', '/admin/sms/settings', adminToken, {
    maxPerHour: 3,
    maxPerDay: 10,
    requirePin: false,
    gatewayPhone: '0919000999',
    webhookEnabled: true,
    otpEnabled: true,
    gatewayApiUrl: 'https://user:pass@api.sms-gate.app/3rdparty/v1/messages',
    gatewayUsername: 'my-cloud-user',
    gatewayPassword: testGatewayPassword,
    gatewaySimNumber: 2,
    sendReplies: true,
  });
  assert.equal(badUrlRes.statusCode, 422);

  // Save valid Cloud Server + SIM 2 config
  const saveRes = await send('PUT', '/admin/sms/settings', adminToken, {
    maxPerHour: 3,
    maxPerDay: 10,
    requirePin: false,
    gatewayPhone: '+84919000999',
    webhookEnabled: true,
    otpEnabled: true,
    gatewayApiUrl: 'https://api.sms-gate.app/3rdparty/v1/messages',
    gatewayUsername: 'my-cloud-user',
    gatewayPassword: testGatewayPassword,
    gatewaySimNumber: 2,
    sendReplies: true,
  });
  assert.equal(saveRes.statusCode, 200, saveRes.body);
  const savedJson = saveRes.json();
  assert.equal(savedJson.hasGatewayPassword, true);
  assert.equal(savedJson.gatewaySimNumber, 2);
  assert.equal(savedJson.gatewayPassword, undefined);
  assert.equal(savedJson.gatewayPasswordEnc, undefined);

  // Verify DB stores encrypted password, not plaintext
  const rawRow = await db.pool.query("SELECT value FROM system_settings WHERE key='sms_settings'");
  const storedText = JSON.stringify(rawRow.rows[0].value);
  assert.ok(!storedText.includes(testGatewayPassword));
  assert.ok(rawRow.rows[0].value.gatewayPasswordEnc.startsWith('v2:'));

  // Updating another field without gatewayPassword preserves password
  const updateAgain = await send('PUT', '/admin/sms/settings', adminToken, {
    maxPerHour: 5,
    maxPerDay: 20,
    requirePin: true,
    gatewayPhone: '+84919000888',
    webhookEnabled: true,
    otpEnabled: true,
    gatewayApiUrl: 'https://api.sms-gate.app/3rdparty/v1/messages',
    gatewayUsername: 'my-cloud-user',
    gatewaySimNumber: 1,
    sendReplies: false,
  });
  assert.equal(updateAgain.statusCode, 200);
  assert.equal(updateAgain.json().hasGatewayPassword, true);
  assert.equal(updateAgain.json().gatewaySimNumber, 1);

  // Citizen SMS config reflects newly updated SIM phone
  const clientCfg = await send('GET', '/sms/config', citizenToken);
  assert.equal(clientCfg.statusCode, 200);
  assert.equal(clientCfg.json().gatewayPhone, '+84919000888');

  // Intercept outbound fetch to verify dynamic SMS Gateway & Test SMS
  const sentCalls: Array<{ url: string; auth: string | null; body: any }> = [];
  const origFetch = globalThis.fetch;
  globalThis.fetch = (async (input: any, init?: any) => {
    const auth = init?.headers?.Authorization ?? init?.headers?.authorization ?? null;
    sentCalls.push({
      url: String(input),
      auth,
      body: JSON.parse(String(init?.body ?? '{}')),
    });
    return new Response(JSON.stringify({ id: 'msg-1' }), { status: 202 });
  }) as typeof fetch;

  try {
    // Test SMS forbidden for citizen
    const forbiddenTest = await send('POST', '/admin/sms/test', citizenToken, { phone: '0981112233' });
    assert.equal(forbiddenTest.statusCode, 403);

    // Admin sends test SMS
    const testRes = await send('POST', '/admin/sms/test', adminToken, { phone: '0981112233' });
    assert.equal(testRes.statusCode, 201, testRes.body);
    assert.equal(testRes.json().sent, true);

    // Citizen registers now without restarting server -> sends OTP via newly saved gateway & SIM 1
    const regEnabled = await send('POST', '/auth/register', undefined, {
      phone: '0981112233',
      displayName: 'Người dân test 1',
      password: testUserPassword,
    });
    assert.equal(regEnabled.statusCode, 201, regEnabled.body);
    assert.equal(regEnabled.json().verification, 'pending');

    assert.equal(sentCalls.length, 2);
    const [testCall, otpCall] = sentCalls;
    assert.ok(testCall && otpCall);
    assert.equal(testCall.url, 'https://api.sms-gate.app/3rdparty/v1/messages');
    assert.equal(
      testCall.auth,
      'Basic ' + Buffer.from(`my-cloud-user:${testGatewayPassword}`).toString('base64'),
    );
    assert.equal(testCall.body.simNumber, 1);
    assert.equal(otpCall.body.simNumber, 1);
    assert.ok(String(otpCall.body.textMessage.text).includes('Ma OTP'));
  } finally {
    globalThis.fetch = origFetch;
  }
});
