import { before, after, test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { hash } from '@node-rs/argon2';
import sharp from 'sharp';
import { createApp } from '../src/app.js';
import { loadConfig } from '../src/common/config.js';
import { createDatabase, Database } from '../src/common/database.js';
import { passwordOptions, AuthService } from '../src/auth/auth.service.js';
import { startTestPostgres } from './postgres.js';

let app: Awaited<ReturnType<typeof createApp>>, db: Database;
let postgres: Awaited<ReturnType<typeof startTestPostgres>>;
let citizen: string, other: string, admin: string, rescue: string, limited: string;
const ids: Record<string, string> = {};
const password = randomBytes(24).toString('base64url');
let config: ReturnType<typeof loadConfig>;
const data = () => ({ types: ['Sơ tán', 'Nước uống'], people: 4, elderly: 1, children: 1, disabled: 0,
  special: 0, specialNotes: '', description: 'Gia đình mắc kẹt, cần nước uống và sơ tán.', urgency: 'Cao',
  address: 'Địa điểm kiểm thử', landmark: '', latitude: 0, longitude: 0, locationSource: 'pin',
  locationConfirmedAt: new Date().toISOString(), clientActionAt: new Date().toISOString(), evidenceIds: [] as string[] });
const send = (method: string, url: string, token?: string, payload?: unknown, revision?: number) => app.inject({
  method: method as any, url: '/api/v1' + url, payload: payload as any,
  headers: { ...(token ? { authorization: 'Bearer ' + token } : {}), ...(revision ? { 'if-match': `"${revision}"` } : {}) },
});
async function account(name: string, phone: string, role = 'citizen', permissions: string[] = []) {
  const id = randomUUID(); ids[name] = id;
  await db.pool.query(`INSERT INTO accounts(id,phone,display_name,password_hash,role,permissions,phone_verified_at,team_approved,is_test_account)
    VALUES($1,$2,$3,$4,$5,$6,now(),$7,true)`, [id, phone, name, await hash(password, passwordOptions), role, permissions, role === 'rescue']);
  const result = await send('POST', '/auth/login', undefined, { phone, password });
  assert.equal(result.statusCode, 201, result.body);
  return result.json().token as string;
}
async function create(token = citizen, override: Record<string, unknown> = {}) {
  return send('POST', '/requests', token, { operationId: randomUUID(), data: { ...data(), ...override } });
}
async function clear() {
  await db.pool.query('TRUNCATE operation_receipts,notices,fraud_reports,request_history,evidence,assignments,relief_requests RESTART IDENTITY CASCADE');
}
before(async () => {
  postgres = await startTestPostgres();
  db = createDatabase(postgres.url);
  await db.migrate();
  config = loadConfig({ NODE_ENV: 'test', DATABASE_URL: postgres.url, LOGIN_ATTEMPTS_PER_MINUTE: '1000',
    MEDIA_DIRECTORY: await mkdtemp(join(tmpdir(), 'dacn-media-test-')) });
  app = await createApp(config, db);
  citizen = await account('citizen', '+12025550101');
  other = await account('other', '+12025550102');
  admin = await account('admin', '+12025550103', 'admin', ['requests:read', 'requests:review']);
  rescue = await account('rescue', '+12025550104', 'rescue');
  limited = await account('limited', '+12025550105', 'admin');
});
after(async () => { await app?.close(); await db?.pool.end(); await postgres?.stop(); });

test('Sprint 3: redact waiting tasks, link owners, serialize competing claims, transfer and return', async () => {
  await clear();
  const secondTeam=await account('second-team','+12025550119','rescue');
  const primary=(await create()).json().requestId;
  const linked=(await create(other)).json().requestId;
  for(const id of [primary,linked]) {
    const reviewed=await send('POST',`/requests/${id}/reviews`,admin,{operationId:randomUUID(),decision:'valid',reason:''},1);
    assert.equal(reviewed.statusCode,201,reviewed.body);
  }
  const action=(id:string,token:string,revision:number,command:unknown)=>
    send('POST',`/dispatch/${id}/actions`,token,{revision,command,operationId:randomUUID()});
  const list=(mode:string,token:string,filters='')=>send('GET',`/dispatch?mode=${mode}${filters}`,token);
  assert.equal((await list('admin',limited)).statusCode,403);
  assert.equal((await list('waiting',citizen)).statusCode,403);
  assert.equal((await send('GET',`/dispatch/${primary}`,other)).statusCode,404);
  assert.equal((await send('GET',`/dispatch/${primary}`,rescue)).statusCode,404);
  await db.pool.query('UPDATE accounts SET team_approved=false WHERE id=$1',[ids['second-team']]);
  assert.ok([401,403].includes((await list('waiting',secondTeam)).statusCode));
  await db.pool.query('UPDATE accounts SET team_approved=true WHERE id=$1',[ids['second-team']]);
  const linkedResult=await action(linked,admin,2,{action:'link',primaryId:primary,reason:'Đã kiểm tra cùng địa điểm'});
  assert.equal(linkedResult.statusCode,201,linkedResult.body);
  const queue=await list('waiting',rescue,'&type='+encodeURIComponent('Sơ tán')+'&urgency=Cao&lat=0&lon=0&km=5');
  assert.equal(queue.statusCode,200,queue.body);
  const [summary]=queue.json().items;
  assert.deepEqual(queue.json().items.map((r:any)=>r.id),[primary]);
  assert.deepEqual(Object.keys(summary).sort(),['distanceKm','id','people','revision','status','types','urgency','verification']);
  assert.equal(summary.people,4);
  assert.equal((await list('waiting',rescue,'&lat=10&lon=10&km=5')).json().items.length,0);
  const [a,b]=await Promise.all([action(primary,rescue,2,{action:'claim'}),action(primary,secondTeam,2,{action:'claim'})]);
  assert.deepEqual([a.statusCode,b.statusCode].sort(),[201,409],a.body+' / '+b.body);
  const winner=a.statusCode===201?rescue:secondTeam, loser=winner===rescue?secondTeam:rescue;
  const loserId=winner===rescue?ids['second-team']:ids.rescue;
  assert.equal((winner===rescue?b:a).json().code,'TASK_TAKEN');
  assert.equal((await list('waiting',winner)).json().items.length,0);
  assert.equal((await list('assigned',winner)).json().items.length,1);
  assert.equal((await list('assigned',loser)).json().items.length,0);
  assert.equal((await send('GET',`/dispatch/${primary}`,winner)).json().contact.phone,'+12025550101');
  const linkedView=(await send('GET',`/dispatch/${linked}`,other)).json();
  assert.equal(linkedView.status,'accepted');
  assert.equal(linkedView.contact.phone,'+12025550102');
  assert.equal((await action(primary,winner,3,{action:'progress',progress:'arrived'})).statusCode,409);
  assert.equal((await action(primary,winner,3,{action:'progress',progress:'travelling'})).statusCode,201);
  assert.equal((await action(primary,winner,4,{action:'progress',progress:'arrived'})).statusCode,201);
  const adminSearch=await list('admin',admin,'&status=arrived&search='+encodeURIComponent('Địa điểm kiểm thử'));
  assert.equal(adminSearch.statusCode,200,adminSearch.body);
  assert.equal(adminSearch.json().items.length,2);
  assert.equal((await action(primary,admin,5,{action:'assign',teamId:loserId,reason:'Đổi đội theo địa bàn'})).statusCode,201);
  assert.equal((await send('GET',`/dispatch/${primary}`,winner)).statusCode,404);
  assert.equal((await action(primary,loser,6,{action:'return',reason:'  '})).statusCode,422);
  assert.equal((await action(primary,loser,6,{action:'return',reason:'Phương tiện hỏng'})).statusCode,201);
  assert.equal((await list('waiting',rescue)).json().items.length,1);
  const details=(await send('GET',`/dispatch/${primary}`,admin)).json();
  assert.equal(details.teamName,null);
  assert.equal(details.events[0].details.reason,'Phương tiện hỏng');
  const notices=(await send('GET','/notices',other)).json().items;
  assert.equal(notices.filter((notice:any)=>notice.kind==='dispatch.accepted').length,1);
  assert.ok(notices.some((notice:any)=>notice.kind==='dispatch.returned'&&notice.requestId===linked));
  assert.ok((await send('GET','/notices',admin)).json().items.some((notice:any)=>notice.kind==='dispatch.returned'));
  await db.pool.query(`INSERT INTO request_history(request_id,actor_id,action,revision)
    SELECT id,$2,'dispatch.partial',revision FROM relief_requests WHERE id=$1`,[primary,ids.rescue]);
  await db.pool.query("UPDATE relief_requests SET stage='completed' WHERE id=$1",[primary]);
  const finalNotices=(await send('GET','/notices',other)).json().items;
  assert.ok(finalNotices.some((notice:any)=>notice.kind==='dispatch.partial'&&notice.requestId===linked));
  assert.equal(finalNotices.filter((notice:any)=>notice.kind==='dispatch.completed'&&notice.requestId===linked).length,1);
  assert.equal((await list('mine',other,'&status=completed')).json().items[0].id,linked);
});

test('authentication is real; registration never simulates phone verification', async () => {
  assert.equal((await send('GET', '/requests')).statusCode, 401);
  assert.equal((await send('POST', '/auth/login', undefined, { phone: '+12025550101', password: 'wrong' })).statusCode, 401);
  assert.equal((await send('POST', '/auth/register', undefined, {})).json().code, 'SMS_PROVIDER_NOT_CONFIGURED');
  const prod = new AuthService(db, { ...config, NODE_ENV: 'production' });
  await assert.rejects(() => prod.login({ phone: '+12025550101', password }), { status: 401 });
  await db.pool.query('UPDATE accounts SET locked_at=now() WHERE id=$1', [ids.other]);
  assert.equal((await send('GET', '/auth/me', other)).statusCode, 401);
  await db.pool.query('UPDATE accounts SET locked_at=NULL WHERE id=$1', [ids.other]);
  assert.equal((await send('GET', '/requests', limited)).statusCode, 403);
});

test('validates confirmed coordinates and fields; optional photo; owner data stays private', async () => {
  await clear();
  assert.equal((await create(citizen, { people: 0 })).statusCode, 422);
  assert.equal((await create(citizen, { locationConfirmedAt: '' })).statusCode, 422);
  assert.equal((await create(citizen, { latitude: 91 })).statusCode, 422);
  assert.equal((await create(citizen, { urgency: 'Trung' })).statusCode, 422);
  assert.equal((await create(citizen, { ownerId: ids.other })).statusCode, 422);
  const response = await create(); assert.equal(response.statusCode, 201, response.body);
  const id = response.json().requestId;
  const item = await send('GET', '/requests/' + id, citizen);
  assert.equal(item.statusCode, 200); assert.equal(item.json().data.latitude, 0);
  assert.equal(item.json().contact.phone, '+12025550101');
  assert.deepEqual(item.json().evidence, []);
  assert.equal((await send('GET', '/requests/' + id, other)).statusCode, 404);
  assert.equal((await send('GET', '/requests/' + id, rescue)).statusCode, 404);
  assert.equal((await send('GET', '/requests/' + id, admin)).statusCode, 200);
});

test('parallel retries and competing new operations commit exactly one open request', async () => {
  await clear();
  const body = { operationId: randomUUID(), data: data() };
  const responses = await Promise.all(Array.from({ length: 6 }, () => send('POST', '/requests', citizen, body)));
  for (const response of responses) assert.equal(response.statusCode, 201, response.body);
  assert.equal(new Set(responses.map(r => r.json().requestId)).size, 1);
  assert.equal((await db.pool.query('SELECT count(*)::int n FROM request_history')).rows[0].n, 1);
  assert.equal((await send('POST', '/requests', citizen, { ...body, data: { ...body.data, people: 5 } })).statusCode, 409);
  assert.equal((await create()).json().code, 'OPEN_REQUEST_EXISTS');
});

test('Sprint 2 rejects missing and invalid request fields with useful Vietnamese messages', async () => {
  await clear();
  const invalid: Record<string, unknown>[] = [
    { types: [] }, { types: ['Không có trong danh mục'] }, { types: ['Sơ tán', 'Sơ tán'] },
    { people: undefined }, { people: 0 }, { people: -1 }, { people: 1.5 },
    ...['elderly', 'children', 'disabled', 'special'].flatMap(key => [{ [key]: -1 }, { [key]: 5 }]),
    { description: ' ' }, { urgency: 'Trung' }, { address: '', landmark: '' },
    { latitude: 91 }, { longitude: 181 }, { locationConfirmedAt: undefined },
    { clientActionAt: 'invalid' }, { locationSource: 'unknown' },
  ];
  for (const override of invalid) {
    const response = await create(citizen, override);
    assert.equal(response.statusCode, 422, response.body);
    const body = response.json();
    assert.equal(body.code, 'VALIDATION_FAILED');
    assert.ok(body.fields.length > 0);
    for (const field of body.fields) {
      assert.match(field.message, /[\u00c0-\u1ef9]/, 'Validation must explain the problem in Vietnamese');
      assert.doesNotMatch(field.message, /Invalid input|expected|undefined|ZodError/i);
    }
  }
  assert.equal((await db.pool.query('SELECT count(*)::int n FROM relief_requests')).rows[0].n, 0);
  for (const override of [{}, { address: '', landmark: 'Cổng màu xanh' },
    { elderly: 4, children: 4, disabled: 4, special: 4 }, { latitude: 0, longitude: 0 }]) {
    await clear();
    assert.equal((await create(citizen, override)).statusCode, 201);
  }
});

test('edit uses version; cancellation needs explicit confirmation and server receipt before reopening', async () => {
  await clear(); const id = (await create()).json().requestId;
  const update = { operationId: randomUUID(), data: { ...data(), longitude: 106, address: 'Đã sửa địa chỉ' } };
  assert.equal((await send('PUT', '/requests/' + id, citizen, update)).statusCode, 428);
  assert.equal((await send('PUT', '/requests/' + id, citizen, update, 1)).json().revision, 2);
  assert.equal((await send('PUT', '/requests/' + id, citizen, { ...update, operationId: randomUUID() }, 1)).statusCode, 409);
  assert.equal((await send('GET', '/requests/' + id, citizen)).json().data.longitude, 106);
  assert.equal((await send('POST', '/requests/' + id + '/cancel', citizen, { operationId: randomUUID(), confirmed: false }, 2)).statusCode, 422);
  const operation = { operationId: randomUUID(), confirmed: true };
  const cancelled = await send('POST', '/requests/' + id + '/cancel', citizen, operation, 2);
  assert.equal(cancelled.json().stage, 'cancelled', cancelled.body);
  assert.deepEqual((await send('POST', '/requests/' + id + '/cancel', citizen, operation, 2)).json(), cancelled.json());
  assert.equal((await create()).statusCode, 201);
  assert.equal((await send('GET', '/requests/' + id, citizen)).json().history[0].action, 'cancelled');
});

test('verification and reports are authorized, audited and notify without automatically cancelling', async () => {
  await clear(); const id = (await create()).json().requestId;
  const path = '/requests/' + id;
  const review = { operationId: randomUUID(), decision: 'needs_info', reason: 'Vui lòng bổ sung hướng dẫn vị trí' };
  assert.equal((await send('POST', path + '/reviews', citizen, review, 1)).statusCode, 403);
  assert.equal((await send('POST', path + '/reviews', limited, review, 1)).statusCode, 403);
  assert.equal((await send('POST', path + '/reviews', admin, { ...review, reason: '' }, 1)).statusCode, 422);
  assert.equal((await send('POST', path + '/reviews', admin, review, 1)).json().verification, 'needs_info');
  assert.equal((await send('GET', '/notices', citizen)).json().items.length, 1);
  assert.equal((await send('GET', '/notices', other)).json().items.length, 0);
  const report = { operationId: randomUUID(), reason: 'Địa điểm cần kiểm tra lại' };
  assert.equal((await send('POST', path + '/reports', citizen, report)).statusCode, 403);
  assert.equal((await send('POST', path + '/reports', rescue, report)).statusCode, 201);
  assert.equal((await send('POST', path + '/reviews', admin, { ...review, operationId: randomUUID(), decision: 'invalid', reason: 'Thông tin chưa khớp' }, 3)).json().stage, 'waiting');
  assert.equal((await create()).json().code, 'OPEN_REQUEST_EXISTS');
  const detail = (await send('GET', path, admin)).json();
  assert.equal(detail.reports.length, 1); assert.equal(typeof detail.clockDifferenceSeconds, 'number');
  assert.equal((await send('GET', path + '/similar', citizen)).statusCode, 403);
  await assert.rejects(() => db.pool.query("UPDATE request_history SET action='edited'"), /append.only/);
});

test('cancellation and assignment cannot both succeed; accepted request cannot be cancelled or edited', async () => {
  await clear(); const id = (await create()).json().requestId;
  const client = await db.pool.connect();
  await client.query('BEGIN');
  await client.query('SELECT id FROM relief_requests WHERE id=$1 FOR UPDATE', [id]);
  const cancellation = send('POST', '/requests/' + id + '/cancel', citizen, { operationId: randomUUID(), confirmed: true }, 1);
  await client.query('INSERT INTO assignments(id,request_id,rescuer_id) VALUES($1,$2,$3)', [randomUUID(), id, ids.rescue]);
  await client.query("UPDATE relief_requests SET stage='accepted',revision=revision+1 WHERE id=$1", [id]);
  await client.query('COMMIT'); client.release();
  assert.equal((await cancellation).statusCode, 409);
  assert.equal((await send('GET', '/requests/' + id, rescue)).statusCode, 200);
  assert.equal((await send('PUT', '/requests/' + id, citizen, { operationId: randomUUID(), data: data() }, 2)).statusCode, 409);
  const impossible = await db.pool.connect();
  try {
    await impossible.query('BEGIN');
    await impossible.query("UPDATE relief_requests SET stage='cancelled',cancelled_at=now() WHERE id=$1", [id]);
    await assert.rejects(() => impossible.query('COMMIT'), /consistently/);
  } finally { await impossible.query('ROLLBACK'); impossible.release(); }
});

function multipartImage(bytes: Buffer, metadata: unknown) {
  const boundary = 'test-' + randomUUID();
  return { boundary, payload: Buffer.concat([Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="metadata"\r\n\r\n${JSON.stringify(metadata)}\r\n--${boundary}\r\nContent-Disposition: form-data; name="image"; filename="camera.jpg"\r\nContent-Type: image/jpeg\r\n\r\n`), bytes, Buffer.from(`\r\n--${boundary}--\r\n`)]) };
}
test('real image decode, watermark, thumbnail, idempotent upload and private authenticated download', async () => {
  await clear();
  const bytes = await sharp({ create: { width: 640, height: 480, channels: 3, background: '#aabbcc' } }).jpeg().toBuffer();
  const meta = { operationId: randomUUID(), capturedAt: new Date().toISOString(), latitude: 0, longitude: 0 };
  const postImage = async (image: Buffer, metadata = meta) => {
    const part = multipartImage(image, metadata);
    return app.inject({ method: 'POST', url: '/api/v1/evidence', headers: { authorization: 'Bearer ' + citizen, 'content-type': 'multipart/form-data; boundary=' + part.boundary }, payload: part.payload });
  };
  assert.equal((await postImage(Buffer.from('not a real image'))).statusCode, 422);
  const uploaded = await postImage(bytes); assert.equal(uploaded.statusCode, 201, uploaded.body);
  const imageId = uploaded.json().id;
  assert.equal((await postImage(bytes)).json().id, imageId);
  const id = (await create(citizen, { evidenceIds: [imageId] })).json().requestId;
  const downloaded = await send('GET', '/evidence/' + imageId, citizen);
  assert.equal(downloaded.statusCode, 200);
  assert.equal((await sharp(downloaded.rawPayload).metadata()).height, 544);
  const thumb = await send('GET', '/evidence/' + imageId + '?thumbnail=1', admin);
  assert.equal((await sharp(thumb.rawPayload).metadata()).width, 320);
  assert.equal((await send('GET', '/evidence/' + imageId, other)).statusCode, 404);
  assert.equal((await send('GET', '/evidence/' + imageId)).statusCode, 401);
  const cached = await app.inject({ method: 'GET', url: '/api/v1/evidence/' + imageId, headers: { authorization: 'Bearer ' + citizen, 'if-none-match': String(downloaded.headers.etag) } });
  assert.equal(cached.statusCode, 304);
  assert.equal((await send('GET', '/requests/' + id, admin)).json().evidence.length, 1);
  const bad = await create(other, { evidenceIds: [imageId] }); assert.equal(bad.json().code, 'INVALID_EVIDENCE');
  assert.equal((await db.pool.query('SELECT count(*)::int n FROM relief_requests WHERE owner_id=$1', [ids.other])).rows[0].n, 0);
  await send('POST','/requests/'+id+'/cancel',citizen,{operationId:randomUUID(),confirmed:true},1);
  const main=(await create()).json();
  const newImage=await postImage(bytes,{...meta,operationId:randomUUID()});
  assert.equal(newImage.statusCode,201,newImage.body);
  const append={operationId:randomUUID(),evidenceIds:[newImage.json().id]};
  const linked=await send('PUT','/requests/'+main.requestId+'/evidence',citizen,append,1);
  assert.equal(linked.json().revision,2,linked.body);
  assert.deepEqual((await send('PUT','/requests/'+main.requestId+'/evidence',citizen,append,1)).json(),linked.json());
  assert.equal((await send('PUT','/requests/'+main.requestId+'/evidence',citizen,{...append,operationId:randomUUID()},1)).statusCode,409);
});

test('similarity includes distant matching text as well as nearby candidates; history is authorized and paginated',async()=>{
  await clear();
  const source=(await create()).json().requestId;
  const distant=(await create(other,{latitude:50,longitude:60})).json().requestId;
  const people=await db.pool.query(`INSERT INTO accounts(id,phone,display_name,password_hash,role,phone_verified_at,is_test_account)
    SELECT gen_random_uuid(),'+1202555'||lpad((200+n)::text,4,'0'),'Fixture',a.password_hash,'citizen',now(),true
    FROM generate_series(1,32)n CROSS JOIN (SELECT password_hash FROM accounts WHERE id=$1)a RETURNING id`,[ids.citizen]);
  for(let i=0;i<people.rows.length;i++){
    const values={...data(),description:'Nội dung khác biệt',latitude:0.001*(i+1),longitude:0};
    await db.pool.query('INSERT INTO relief_requests(id,owner_id,data,latitude,longitude,client_action_at) VALUES($1,$2,$3::jsonb,$4,$5,$6)',
      [randomUUID(),people.rows[i].id,JSON.stringify(values),values.latitude,0,values.clientActionAt]);
  }
  const result=await send('GET','/requests/'+source+'/similar',admin);
  assert.equal(result.statusCode,200,result.body);
  assert.equal(result.json().items.some((item:any)=>item.id===distant),true);
  assert.equal((await send('GET','/requests/'+source+'/similar',limited)).statusCode,403);
  for(let i=0;i<24;i++)await db.pool.query("INSERT INTO request_history(request_id,actor_id,action,revision,details) VALUES($1,$2,'fixture',1,'{}')",[source,ids.citizen]);
  const page=await send('GET','/requests/'+source+'/history',citizen);
  assert.equal(page.json().items.length,20);
  const tail=await send('GET','/requests/'+source+'/history?before='+page.json().nextCursor,citizen);
  assert.equal(tail.json().items.length,5);
  assert.equal((await send('GET','/requests/'+source+'/history',other)).statusCode,404);
});

test('login throttling, expired sessions and unverified accounts fail safely',async()=>{
  const throttled=await createApp({...config,LOGIN_ATTEMPTS_PER_MINUTE:2},db);
  try{
    for(let i=0;i<2;i++)assert.equal((await throttled.inject({method:'POST',url:'/api/v1/auth/login',payload:{phone:'+12025550101',password:'wrong'}})).statusCode,401);
    const blocked=await throttled.inject({method:'POST',url:'/api/v1/auth/login',payload:{phone:'+12025550101',password}});
    assert.equal(blocked.statusCode,429);assert.ok(blocked.headers['retry-after']);
  }finally{await throttled.close();}
  await db.pool.query('UPDATE accounts SET phone_verified_at=NULL WHERE id=$1',[ids.other]);
  assert.equal((await send('POST','/auth/login',undefined,{phone:'+12025550102',password})).statusCode,403);
  await db.pool.query('UPDATE accounts SET phone_verified_at=now() WHERE id=$1',[ids.other]);
  await db.pool.query('UPDATE sessions SET expires_at=now()-interval \'1 minute\' WHERE account_id=$1',[ids.other]);
  assert.equal((await send('GET','/auth/me',other)).statusCode,401);
});

test('committed operations survive app restart and migrations can be run twice', async () => {
  await clear(); const body = { operationId: randomUUID(), data: data() };
  const first = (await send('POST', '/requests', citizen, body)).json();
  await app.close(); await db.migrate(); app = await createApp(config, db);
  assert.deepEqual((await send('POST', '/requests', citizen, body)).json(), first);
});

test('dispatch location privacy on PostgreSQL: rounded distance in mode=waiting and km validation', async () => {
  await clear();
  const ownerA = await account('citizen-a', '+12025550131');
  const ownerB = await account('citizen-b', '+12025550132');

  const req1 = await create(ownerA, { latitude: 16.4611, longitude: 107.5911 });
  assert.equal(req1.statusCode, 201, req1.body);
  const req2 = await create(ownerB, { latitude: 16.4644, longitude: 107.5944 });
  assert.equal(req2.statusCode, 201, req2.body);

  await db.pool.query("UPDATE relief_requests SET stage='waiting', verification='valid' WHERE id=ANY($1::uuid[])", [
    [req1.json().requestId, req2.json().requestId],
  ]);

  const queryWaiting = await send('GET', '/dispatch?mode=waiting&lat=16.50&lon=107.60&km=10', rescue);
  assert.equal(queryWaiting.statusCode, 200, queryWaiting.body);
  const items = queryWaiting.json().items;
  assert.equal(items.length, 2);
  assert.equal(items[0].distanceKm, items[1].distanceKm);

  const invalidKm = await send('GET', '/dispatch?mode=waiting&lat=16.50&lon=107.60&km=7', rescue);
  assert.equal(invalidKm.statusCode, 422, invalidKm.body);
});

test('dispatch comprehensive rules: return task, progress order, admin transfer, no chain link, unapproved team, 404 access, redacted queue card', async () => {
  await clear();
  const teamAlpha = await account('team-alpha', '+12025550181', 'rescue');
  const teamBeta = await account('team-beta', '+12025550182', 'rescue');
  const teamUnapproved = await account('team-unapproved', '+12025550183', 'rescue');
  await db.pool.query("UPDATE accounts SET team_approved=false WHERE id=$1", [ids['team-unapproved']]);

  const ownerA = await account('owner-a', '+12025550184');
  const ownerB = await account('owner-b', '+12025550185');
  const ownerC = await account('owner-c', '+12025550186');

  const resA = await create(ownerA, { address: '123 Đường Lũ', latitude: 16.46, longitude: 107.59 });
  assert.equal(resA.statusCode, 201, resA.body);
  const reqA = resA.json().requestId;

  const resB = await create(ownerB, { address: '456 Đường Lũ', latitude: 16.47, longitude: 107.60 });
  assert.equal(resB.statusCode, 201, resB.body);
  const reqB = resB.json().requestId;

  const resC = await create(ownerC, { address: '789 Đường Lũ', latitude: 16.48, longitude: 107.61 });
  assert.equal(resC.statusCode, 201, resC.body);
  const reqC = resC.json().requestId;

  await db.pool.query("UPDATE relief_requests SET stage='waiting', verification='valid' WHERE id=ANY($1::uuid[])", [
    [reqA, reqB, reqC],
  ]);

  // 1. Thẻ trong hàng chờ KHÔNG chứa phone, address, latitude, longitude
  const queueRes = await send('GET', '/dispatch?mode=waiting', teamAlpha);
  assert.equal(queueRes.statusCode, 200, queueRes.body);
  const queueCards = queueRes.json().items;
  assert.ok(queueCards.length >= 3);
  for (const card of queueCards) {
    assert.equal(card.phone, undefined, 'Thẻ hàng chờ không được chứa phone');
    assert.equal(card.address, undefined, 'Thẻ hàng chờ không được chứa address');
    assert.equal(card.region, undefined, 'Thẻ hàng chờ không được chứa region/address');
    assert.equal(card.latitude, undefined, 'Thẻ hàng chờ không được chứa latitude');
    assert.equal(card.longitude, undefined, 'Thẻ hàng chờ không được chứa longitude');
    assert.ok('distanceKm' in card, 'Thẻ hàng chờ có distanceKm');
  }

  // 2. Đội chưa duyệt bị chặn
  const unapprovedClaim = await send('POST', `/dispatch/${reqA}/actions`, teamUnapproved, {
    revision: 1, command: { action: 'claim' }, operationId: randomUUID(),
  });
  assert.ok([401, 403].includes(unapprovedClaim.statusCode), 'Đội chưa duyệt gọi action claim phải bị chặn 401/403');

  const assignUnapproved = await send('POST', `/dispatch/${reqA}/actions`, admin, {
    revision: 1, command: { action: 'assign', teamId: ids['team-unapproved'], reason: 'Chỉ định' }, operationId: randomUUID(),
  });
  assert.equal(assignUnapproved.statusCode, 422, 'Gán cho đội chưa duyệt phải nhận 422');
  assert.equal(assignUnapproved.json().code, 'TEAM_NOT_AVAILABLE');

  // 3. Đội khác xem chi tiết nhận 404
  const claimA = await send('POST', `/dispatch/${reqA}/actions`, teamAlpha, {
    revision: 1, command: { action: 'claim' }, operationId: randomUUID(),
  });
  assert.equal(claimA.statusCode, 201, claimA.body);

  const teamBetaView = await send('GET', `/dispatch/${reqA}`, teamBeta);
  assert.equal(teamBetaView.statusCode, 404, 'Đội khác không phụ trách xem chi tiết phải nhận 404');
  assert.equal(teamBetaView.json().code, 'REQUEST_NOT_FOUND');

  // 4. Cập nhật tiến độ sai thứ tự bị chặn
  const skipProgress = await send('POST', `/dispatch/${reqA}/actions`, teamAlpha, {
    revision: 2, command: { action: 'progress', progress: 'arrived' }, operationId: randomUUID(),
  });
  assert.equal(skipProgress.statusCode, 409, 'Nhảy cóc tiến độ từ accepted lên arrived phải bị chặn 409');
  assert.equal(skipProgress.json().code, 'INVALID_PROGRESS');

  const validProgress1 = await send('POST', `/dispatch/${reqA}/actions`, teamAlpha, {
    revision: 2, command: { action: 'progress', progress: 'travelling' }, operationId: randomUUID(),
  });
  assert.equal(validProgress1.statusCode, 201, validProgress1.body);

  const repeatProgress = await send('POST', `/dispatch/${reqA}/actions`, teamAlpha, {
    revision: 3, command: { action: 'progress', progress: 'travelling' }, operationId: randomUUID(),
  });
  assert.equal(repeatProgress.statusCode, 409, 'Cập nhật lại tiến độ cũ phải bị chặn 409');
  assert.equal(repeatProgress.json().code, 'INVALID_PROGRESS');

  // 5. Admin chuyển đội
  const transferRes = await send('POST', `/dispatch/${reqA}/actions`, admin, {
    revision: 3, command: { action: 'assign', teamId: ids['team-beta'], reason: 'Đội Beta gần hơn' }, operationId: randomUUID(),
  });
  assert.equal(transferRes.statusCode, 201, transferRes.body);
  assert.equal(transferRes.json().teamName, 'team-beta');

  assert.equal((await send('GET', `/dispatch/${reqA}`, teamAlpha)).statusCode, 404, 'Đội cũ Alpha mất quyền xem chi tiết');
  assert.equal((await send('GET', `/dispatch/${reqA}`, teamBeta)).statusCode, 200, 'Đội mới Beta xem được chi tiết');

  // 6. Trả nhiệm vụ
  const returnRes = await send('POST', `/dispatch/${reqA}/actions`, teamBeta, {
    revision: 4, command: { action: 'return', reason: 'Xe bị sự cố ngập nước' }, operationId: randomUUID(),
  });
  assert.equal(returnRes.statusCode, 201, returnRes.body);
  assert.equal(returnRes.json().status, 'waiting');

  const queueAfterReturn = await send('GET', '/dispatch?mode=waiting', teamAlpha);
  assert.ok(queueAfterReturn.json().items.some((item: any) => item.id === reqA), 'Yêu cầu phải quay lại hàng chờ');

  // 7. Liên kết không tạo chuỗi
  const link1 = await send('POST', `/dispatch/${reqB}/actions`, admin, {
    revision: 1, command: { action: 'link', primaryId: reqC, reason: 'Cùng hộ gia đình' }, operationId: randomUUID(),
  });
  assert.equal(link1.statusCode, 201, link1.body);

  const chainLink = await send('POST', `/dispatch/${reqA}/actions`, admin, {
    revision: 5, command: { action: 'link', primaryId: reqB, reason: 'Tạo chuỗi liên kết' }, operationId: randomUUID(),
  });
  assert.equal(chainLink.statusCode, 409, 'Liên kết vào đơn phụ đã được link phải bị chặn 409');
  assert.equal(chainLink.json().code, 'LINK_UNAVAILABLE');
});

test('POST /api/v1/auth/consent records consent_version and consented_at for current actor', async () => {
  await clear();
  const consentOwner = await account('consent-user', '+12025550199');
  const res = await send('POST', '/auth/consent', consentOwner, { version: '2026.1' });
  assert.equal(res.statusCode, 201, res.body);
  assert.equal(res.json().consented, true);
  assert.equal(res.json().consentVersion, '2026.1');
  assert.ok(res.json().consentedAt);

  const row = (await db.pool.query('SELECT consent_version, consented_at FROM accounts WHERE id=$1', [ids['consent-user']])).rows[0];
  assert.equal(row.consent_version, '2026.1');
  assert.ok(row.consented_at);
});

test('US-001/006/007: registration, password change and display name management with PostgreSQL', async () => {
  const rand = Math.floor(100000 + Math.random() * 800000);
  const p1 = `+84912${rand}`;
  const p2 = `+84913${rand}`;
  const p3 = `+84914${rand}`;

  // 1. Tắt cờ DEMO_AUTO_VERIFY: đăng ký trả 503 SMS_PROVIDER_NOT_CONFIGURED
  const regNoDemo = await send('POST', '/auth/register', undefined, {
    phone: p1,
    displayName: 'Người Dân Mới 1',
    password: 'SecurePassword123!',
  });
  assert.equal(regNoDemo.statusCode, 503);
  assert.equal(regNoDemo.json().code, 'SMS_PROVIDER_NOT_CONFIGURED');

  // Khởi tạo app với DEMO_AUTO_VERIFY=true để kiểm thử luồng demo
  const demoConfig = loadConfig({
    NODE_ENV: 'test',
    DATABASE_URL: postgres.url,
    LOGIN_ATTEMPTS_PER_MINUTE: '1000',
    DEMO_AUTO_VERIFY: 'true',
    MEDIA_DIRECTORY: config.mediaDirectory,
  });
  const demoApp = await createApp(demoConfig, db);
  const demoSend = (method: string, url: string, token?: string, payload?: unknown) => demoApp.inject({
    method: method as any,
    url: '/api/v1' + url,
    payload: payload as any,
    headers: token ? { authorization: 'Bearer ' + token } : {},
  });

  // 2. Mật khẩu yếu bị từ chối (422 WEAK_PASSWORD)
  const shortPass = await demoSend('POST', '/auth/register', undefined, {
    phone: p2, displayName: 'Người Dân Mới 2', password: '123',
  });
  assert.equal(shortPass.statusCode, 422);
  assert.equal(shortPass.json().code, 'WEAK_PASSWORD');

  const phonePass = await demoSend('POST', '/auth/register', undefined, {
    phone: p2, displayName: 'Người Dân Mới 2', password: p2,
  });
  assert.equal(phonePass.statusCode, 422);
  assert.equal(phonePass.json().code, 'WEAK_PASSWORD');

  const commonPass = await demoSend('POST', '/auth/register', undefined, {
    phone: p2, displayName: 'Người Dân Mới 2', password: 'password123',
  });
  assert.equal(commonPass.statusCode, 422);
  assert.equal(commonPass.json().code, 'WEAK_PASSWORD');

  // 3. Đăng ký khi bật demo: thành công và đăng nhập được ngay
  const regOk = await demoSend('POST', '/auth/register', undefined, {
    phone: p3, displayName: 'Nguyễn Văn Test', password: 'ValidPassword123!',
  });
  assert.equal(regOk.statusCode, 201, regOk.body);
  assert.equal(regOk.json().accepted, true);
  assert.equal(regOk.json().verification, 'verified');

  const loginRes = await demoSend('POST', '/auth/login', undefined, {
    phone: p3, password: 'ValidPassword123!',
  });
  assert.equal(loginRes.statusCode, 201, loginRes.body);
  const tokenSession1 = loginRes.json().token;
  assert.ok(tokenSession1);
  assert.equal(loginRes.json().account.displayName, 'Nguyễn Văn Test');
  assert.equal(loginRes.json().account.role, 'citizen');

  // 4. Đăng ký lại số đã tồn tại: trả phản hồi giống hệt thành công, không đổi gì
  const regDuplicate = await demoSend('POST', '/auth/register', undefined, {
    phone: p3, displayName: 'Tên Khác Thử Đổi', password: 'DifferentPassword999!',
  });
  assert.equal(regDuplicate.statusCode, 201, regDuplicate.body);
  assert.equal(regDuplicate.json().accepted, true);
  assert.equal(regDuplicate.json().verification, 'verified');

  const checkOldLogin = await demoSend('POST', '/auth/login', undefined, {
    phone: p3, password: 'ValidPassword123!',
  });
  assert.equal(checkOldLogin.statusCode, 201, 'Vẫn đăng nhập được bằng mật khẩu cũ');
  const tokenSession2 = checkOldLogin.json().token;
  assert.equal(checkOldLogin.json().account.displayName, 'Nguyễn Văn Test', 'Tên không bị đổi');

  const checkBadLogin = await demoSend('POST', '/auth/login', undefined, {
    phone: p3, password: 'DifferentPassword999!',
  });
  assert.equal(checkBadLogin.statusCode, 401);

  // 5. Đổi mật khẩu (PUT /auth/password)
  const changeFail = await demoSend('PUT', '/auth/password', tokenSession2, {
    currentPassword: 'WrongPassword999!', newPassword: 'BrandNewPassword888!',
  });
  assert.equal(changeFail.statusCode, 401);
  assert.equal(changeFail.json().code, 'INVALID_CREDENTIALS');

  const changeWeak = await demoSend('PUT', '/auth/password', tokenSession2, {
    currentPassword: 'ValidPassword123!', newPassword: 'admin',
  });
  assert.equal(changeWeak.statusCode, 422);
  assert.equal(changeWeak.json().code, 'WEAK_PASSWORD');

  const changeSuccess = await demoSend('PUT', '/auth/password', tokenSession2, {
    currentPassword: 'ValidPassword123!', newPassword: 'BrandNewPassword888!',
  });
  assert.equal(changeSuccess.statusCode, 200, changeSuccess.body);
  assert.equal(changeSuccess.json().updated, true);

  // Phiên khác (tokenSession1) bị thu hồi
  const testOldSession = await demoSend('GET', '/auth/me', tokenSession1);
  assert.equal(testOldSession.statusCode, 401, 'Phiên khác bị thu hồi');

  // Phiên hiện tại (tokenSession2) vẫn hợp lệ
  const testCurrentSession = await demoSend('GET', '/auth/me', tokenSession2);
  assert.equal(testCurrentSession.statusCode, 200, 'Phiên hiện tại vẫn hoạt động');

  // Đăng nhập lại bằng mật khẩu mới
  const loginNewPass = await demoSend('POST', '/auth/login', undefined, {
    phone: p3, password: 'BrandNewPassword888!',
  });
  assert.equal(loginNewPass.statusCode, 201);

  // 6. Đổi tên hiển thị (PUT /auth/me)
  const nameShort = await demoSend('PUT', '/auth/me', tokenSession2, { displayName: 'A' });
  assert.equal(nameShort.statusCode, 422);

  const forbidPhone = await demoSend('PUT', '/auth/me', tokenSession2, { displayName: 'Tên Mới', phone: '+12025550999' });
  assert.equal(forbidPhone.statusCode, 422);

  const nameOk = await demoSend('PUT', '/auth/me', tokenSession2, { displayName: 'Nguyễn Văn Đã Đổi Tên' });
  assert.equal(nameOk.statusCode, 200, nameOk.body);
  assert.equal(nameOk.json().displayName, 'Nguyễn Văn Đã Đổi Tên');

  const checkNameMe = await demoSend('GET', '/auth/me', tokenSession2);
  assert.equal(checkNameMe.json().displayName, 'Nguyễn Văn Đã Đổi Tên');

  await demoApp.close();
});
