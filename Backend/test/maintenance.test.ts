import test from 'node:test';
import assert from 'node:assert/strict';
import { runMaintenance } from '../src/common/maintenance.js';

test('runMaintenance dry-run counts items, and live run deletes aged sessions, receipts, and unlinked evidence files', async () => {
  const executedSql: string[] = [];
  const deletedFiles: string[] = [];

  const mockDb: any = {
    pool: {
      query: async (sql: string, params?: any[]) => {
        executedSql.push(sql);
        if (sql.includes('SELECT count(*)::int AS count FROM sessions')) {
          return { rows: [{ count: 3 }] };
        }
        if (sql.includes('SELECT count(*)::int AS count FROM otp_challenges')) {
          return { rows: [{ count: 6 }] };
        }
        if (sql.includes('SELECT count(*)::int AS count FROM operation_receipts')) {
          return { rows: [{ count: 5 }] };
        }
        if (sql.includes('SELECT count(*)::int AS count FROM evidence') && sql.includes('request_id IN')) {
          return { rows: [{ count: 1 }] };
        }
        if (sql.includes('SELECT count(*)::int AS count FROM evidence')) {
          return { rows: [{ count: 2 }] };
        }
        if (sql.includes('SELECT count(*)::int AS count FROM relief_requests')) {
          return { rows: [{ count: 4 }] };
        }
        if (sql.includes('DELETE FROM sessions')) {
          return { rowCount: 3 };
        }
        if (sql.includes('DELETE FROM otp_challenges')) {
          return { rowCount: 6 };
        }
        if (sql.includes('DELETE FROM operation_receipts')) {
          return { rowCount: 5 };
        }
        if (sql.includes('UPDATE relief_requests')) {
          return { rowCount: 4 };
        }
        if (sql.includes('SELECT id, storage_key FROM evidence WHERE') && sql.includes('request_id IN')) {
          return {
            rows: [
              { id: '33333333-3333-3333-3333-333333333333', storage_key: '33333333-3333-3333-3333-333333333333.jpg' },
            ],
          };
        }
        if (sql.includes('SELECT id, storage_key FROM evidence')) {
          return {
            rows: [
              { id: '11111111-1111-1111-1111-111111111111', storage_key: '11111111-1111-1111-1111-111111111111.jpg' },
              { id: '22222222-2222-2222-2222-222222222222', storage_key: '22222222-2222-2222-2222-222222222222.jpg' },
            ],
          };
        }
        if (sql.includes('DELETE FROM evidence')) {
          return { rowCount: params?.[0]?.length ?? 0 };
        }
        return { rows: [] };
      },
    },
  };

  const mockStorage: any = {
    put: async () => {},
    get: async () => Buffer.from(''),
    delete: async (key: string) => {
      deletedFiles.push(key);
    },
  };

  // 1. Dry run
  const dryResult = await runMaintenance(mockDb, mockStorage, { dryRun: true, retentionDays: 30, piiRetentionDays: 90 });
  assert.equal(dryResult.dryRun, true);
  assert.equal(dryResult.sessions, 3);
  assert.equal(dryResult.otpChallenges, 6);
  assert.equal(dryResult.operationReceipts, 5);
  assert.equal(dryResult.unlinkedEvidence, 2);
  assert.equal(dryResult.redactedRequests, 4);
  assert.equal(dryResult.purgedEvidence, 1);
  assert.equal(deletedFiles.length, 0, 'Dry run must not delete any files');
  assert.ok(!executedSql.some(sql => sql.includes('DELETE FROM')), 'Dry run must not execute DELETE');

  // 2. Live run
  executedSql.length = 0;
  const liveResult = await runMaintenance(mockDb, mockStorage, { dryRun: false, retentionDays: 30, piiRetentionDays: 90 });
  assert.equal(liveResult.dryRun, false);
  assert.equal(liveResult.sessions, 3);
  assert.equal(liveResult.otpChallenges, 6);
  assert.equal(liveResult.operationReceipts, 5);
  assert.equal(liveResult.unlinkedEvidence, 2);
  assert.equal(liveResult.redactedRequests, 4);
  assert.equal(liveResult.purgedEvidence, 1);

  // Storage should have deleted original and thumbnail files for 2 unlinked + 1 closed evidence (6 files)
  assert.equal(deletedFiles.length, 6);
  assert.ok(deletedFiles.includes('11111111-1111-1111-1111-111111111111.jpg'));
  assert.ok(deletedFiles.includes('11111111-1111-1111-1111-111111111111.thumb.jpg'));
  assert.ok(deletedFiles.includes('22222222-2222-2222-2222-222222222222.jpg'));
  assert.ok(deletedFiles.includes('22222222-2222-2222-2222-222222222222.thumb.jpg'));
  assert.ok(deletedFiles.includes('33333333-3333-3333-3333-333333333333.jpg'));
  assert.ok(deletedFiles.includes('33333333-3333-3333-3333-333333333333.thumb.jpg'));

  // Database DELETE / UPDATE statements should have been executed
  assert.ok(executedSql.some(sql => sql.includes('DELETE FROM sessions')));
  assert.ok(executedSql.some(sql => sql.includes('DELETE FROM otp_challenges')));
  assert.ok(executedSql.some(sql => sql.includes('DELETE FROM operation_receipts')));
  const unlinkedEvSql = executedSql.find(
    sql => sql.includes('SELECT id, storage_key FROM evidence WHERE') && !sql.includes('request_id IN'),
  );
  assert.ok(unlinkedEvSql, 'Must query unlinked evidence');
  assert.ok(
    unlinkedEvSql.includes("kind <> 'hazard'") && unlinkedEvSql.includes('flood_hazards'),
    'Must protect hazard evidence referenced by flood_hazards from 24h unlinked cleanup',
  );
  const piiSql = executedSql.find(sql => sql.includes('UPDATE relief_requests'));
  assert.ok(piiSql, 'Must execute UPDATE relief_requests for PII redaction');
  assert.ok(piiSql.includes("- 'specialNotes'"), 'Must strip specialNotes health/care field per Luật BVDLCN 2025');
  assert.ok(piiSql.includes("- 'specialNeedsNote'"), 'Must also strip legacy specialNeedsNote key');
  assert.ok(executedSql.some(sql => sql.includes('DELETE FROM evidence')));
});
