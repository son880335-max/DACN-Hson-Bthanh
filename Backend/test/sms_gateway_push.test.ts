import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { hash } from '@node-rs/argon2';
import { createApp } from '../src/app.js';
import { passwordOptions } from '../src/auth/auth.service.js';
import { SmsGatewayPhoneVerifier } from '../src/auth/phone-verifier.js';
import { loadConfig } from '../src/common/config.js';
import { createDatabase, Database } from '../src/common/database.js';
import { AndroidSmsGatewayClient } from '../src/sms/sms-gateway.client.js';
import { startTestPostgres } from './postgres.js';

let app: Awaited<ReturnType<typeof createApp>>;
let db: Database;
let postgres: Awaited<ReturnType<typeof startTestPostgres>>;
let citizenToken: string;
const webhookSecret = 'capcom6-webhook-signing-secret-123456';
const pw = randomBytes(20).toString('base64url');
const citizenPhone = '+84912340099';

before(async () => {
  postgres = await startTestPostgres();
  const dir = await mkdtemp(join(tmpdir(), 'flood-sms-push-'));
  const config = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: postgres.url,
    CORS_ORIGINS: 'http://localhost',
    MEDIA_DIRECTORY: dir,
    SMS_WEBHOOK_MODE: 'webhook',
    SMS_WEBHOOK_SECRET: webhookSecret,
  });
  db = createDatabase(config.DATABASE_URL);
  await db.migrate();
  app = await createApp(config, db);

  const citizenId = randomUUID();
  await db.pool.query(
    `INSERT INTO accounts(id,phone,display_name,password_hash,role,permissions,phone_verified_at,team_approved,is_test_account,consent_version,consented_at,consent_withdrawn_at)
     VALUES($1,$2,'Người dân test',$3,'citizen','{}',clock_timestamp(),false,true,'2026.1',clock_timestamp(),NULL)
     ON CONFLICT(phone) DO UPDATE SET
       password_hash = EXCLUDED.password_hash,
       phone_verified_at = clock_timestamp(),
       locked_at = NULL,
       deleted_at = NULL`,
    [citizenId, citizenPhone, await hash(pw, passwordOptions)]
  );
  await db.pool.query('DELETE FROM sms_messages WHERE phone=$1', [citizenPhone]);
  await db.pool.query(
    `UPDATE relief_requests SET stage='cancelled' WHERE owner_id=(SELECT id FROM accounts WHERE phone=$1) AND stage IN ('waiting','accepted')`,
    [citizenPhone]
  );
  const loginRes = await app.inject({
    method: 'POST',
    url: '/api/v1/auth/login',
    payload: { phone: citizenPhone, password: pw },
  });
  assert.equal(loginRes.statusCode, 201, loginRes.body);
  citizenToken = loginRes.json().token;
});

after(async () => {
  await app?.close();
  await db?.pool.end();
  await postgres?.stop();
});

test('loadConfig validates OTP_SENDER_MODE=sms_gateway in production', () => {
  const base = {
    NODE_ENV: 'production',
    DATABASE_URL: 'postgresql://user:pass@127.0.0.1:5432/db?sslmode=require',
    CORS_ORIGINS: 'https://example.com',
    OTP_SENDER_MODE: 'sms_gateway',
  };

  assert.throws(
    () => loadConfig({ ...base }),
    /SMS_GATEWAY_API_URL, SMS_GATEWAY_USERNAME and SMS_GATEWAY_PASSWORD are required/
  );

  assert.throws(
    () => loadConfig({
      ...base,
      SMS_GATEWAY_API_URL: 'http://insecure.local/messages',
      SMS_GATEWAY_USERNAME: 'u',
      SMS_GATEWAY_PASSWORD: 'p',
    }),
    /SMS_GATEWAY_API_URL must use HTTPS in production/
  );

  const ok = loadConfig({
    ...base,
    SMS_GATEWAY_API_URL: 'https://api.sms-gate.app/3rdparty/v1/messages',
    SMS_GATEWAY_USERNAME: 'demo-user',
    SMS_GATEWAY_PASSWORD: 'demo-password',
    SMS_GATEWAY_SIM_NUMBER: '1',
  });
  assert.equal(ok.OTP_SENDER_MODE, 'sms_gateway');
  assert.equal(ok.SMS_GATEWAY_SIM_NUMBER, 1);
});

test('SmsGatewayPhoneVerifier sends capcom6 REST payload with Basic Auth', async () => {
  let capturedUrl = '';
  let capturedAuth = '';
  let capturedBody: any = null;

  const client = new AndroidSmsGatewayClient({
    apiUrl: 'https://api.sms-gate.app/3rdparty/v1/messages',
    username: 'myuser',
    password: 'mypassword',
    simNumber: 1,
    fetchImpl: async (input, init) => {
      capturedUrl = String(input);
      capturedAuth = (init?.headers as Record<string, string>)['Authorization'] ?? '';
      capturedBody = JSON.parse(String(init?.body ?? '{}'));
      return new Response(JSON.stringify({ id: 'msg-1', state: 'Pending' }), { status: 202 });
    },
  });

  const verifier = new SmsGatewayPhoneVerifier(client);
  assert.equal(await verifier.start('acc-1', '+84987654321'), 'pending');
  await verifier.sendOtp({
    phone: '+84987654321',
    purpose: 'register',
    code: '654321',
    expiresAt: new Date(Date.now() + 5 * 60_000),
  });

  assert.equal(capturedUrl, 'https://api.sms-gate.app/3rdparty/v1/messages');
  assert.equal(capturedAuth, 'Basic ' + Buffer.from('myuser:mypassword').toString('base64'));
  assert.deepEqual(capturedBody.phoneNumbers, ['+84987654321']);
  assert.equal(capturedBody.simNumber, 1);
  assert.match(capturedBody.textMessage.text, /654321/);
});

test('webhooks/sms/inbound accepts capcom6 sms:received payload with HMAC signature', async () => {
  const payloadObj = {
    deviceId: 'dev-1',
    event: 'sms:received',
    id: 'evt-1',
    webhookId: 'wh-1',
    payload: {
      messageId: 'm-1',
      phoneNumber: citizenPhone,
      message: 'CUUTRO KC 3 SO TAN, NUOC UONG | Thon 4 xa Cam Thanh tinh Ha Tinh',
      simNumber: 1,
      receivedAt: new Date().toISOString(),
    },
  };
  const rawBody = JSON.stringify(payloadObj);
  const timestamp = String(Math.floor(Date.now() / 1000));
  const signature = createHmac('sha256', webhookSecret)
    .update(`${rawBody}${timestamp}`)
    .digest('hex');

  const badSig = await app.inject({
    method: 'POST',
    url: '/api/v1/webhooks/sms/inbound',
    headers: {
      'content-type': 'application/json',
      'x-timestamp': timestamp,
      'x-signature': '0000',
    },
    payload: rawBody,
  });
  assert.equal(badSig.statusCode, 401);

  const okRes = await app.inject({
    method: 'POST',
    url: '/api/v1/webhooks/sms/inbound',
    headers: {
      'content-type': 'application/json',
      'x-timestamp': timestamp,
      'x-signature': signature,
    },
    payload: rawBody,
  });
  assert.equal(okRes.statusCode, 201);
  const body = okRes.json();
  assert.equal(body.status, 'processed');
  assert.ok(body.requestId);
});

test('POST and DELETE /api/v1/auth/push-token manage device FCM tokens', async () => {
  const fakeFcmToken = 'fcm-device-token-example-1234567890abcdef';

  const regRes = await app.inject({
    method: 'POST',
    url: '/api/v1/auth/push-token',
    headers: { authorization: `Bearer ${citizenToken}` },
    payload: { token: fakeFcmToken, platform: 'android' },
  });
  assert.equal(regRes.statusCode, 201);
  assert.equal(regRes.json().registered, true);

  const saved = await db.pool.query(
    'SELECT token, platform FROM device_push_tokens WHERE token=$1',
    [fakeFcmToken]
  );
  assert.equal(saved.rowCount, 1);
  assert.equal(saved.rows[0].platform, 'android');

  const delRes = await app.inject({
    method: 'DELETE',
    url: '/api/v1/auth/push-token',
    headers: { authorization: `Bearer ${citizenToken}` },
    payload: { token: fakeFcmToken },
  });
  assert.equal(delRes.statusCode, 200);
  assert.equal(delRes.json().unregistered, true);

  const afterDel = await db.pool.query(
    'SELECT token FROM device_push_tokens WHERE token=$1',
    [fakeFcmToken]
  );
  assert.equal(afterDel.rowCount, 0);
});
