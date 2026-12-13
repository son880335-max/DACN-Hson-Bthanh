import 'dotenv/config';
import { loadConfig } from '../src/common/config.js';
import { createDatabase } from '../src/common/database.js';
import { createDefaultStorage } from '../src/evidence/storage.js';
import { runMaintenance } from '../src/common/maintenance.js';

async function main() {
  const isDryRun = process.argv.includes('--dry-run');
  const config = loadConfig();
  const db = createDatabase(config.DATABASE_URL);
  const storage = createDefaultStorage(config);

  try {
    console.log(`Starting maintenance${isDryRun ? ' [DRY RUN]' : ''}...`);
    const result = await runMaintenance(db, storage, {
      dryRun: isDryRun,
      retentionDays: config.OPERATION_RETENTION_DAYS,
    });
    console.log(JSON.stringify({
      event: 'maintenance_completed',
      dryRun: result.dryRun,
      sessionsCleaned: result.sessions,
      otpChallengesCleaned: result.otpChallenges,
      operationReceiptsCleaned: result.operationReceipts,
      unlinkedEvidenceCleaned: result.unlinkedEvidence,
      redactedRequests: result.redactedRequests,
      purgedEvidence: result.purgedEvidence,
    }, null, 2));
  } finally {
    await db.pool.end();
  }
}

main().catch(err => {
  console.error('Maintenance task failed:', err);
  process.exit(1);
});
