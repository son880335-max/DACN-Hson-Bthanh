import 'dotenv/config';
import { randomUUID } from 'node:crypto';
import { hash } from '@node-rs/argon2';
import {
  ADMIN_PERMISSIONS,
  normalizeEmail,
  normalizePhone,
  passwordOptions,
} from '../src/auth/auth.service.js';
import { validatePassword } from '../src/auth/common-passwords.js';
import { loadConfig } from '../src/common/config.js';
import { createDatabase } from '../src/common/database.js';

async function main() {
  const config = loadConfig();
  const rawEmail = process.env.SEED_ADMIN_EMAIL?.trim() ?? '';
  const rawPhone = process.env.SEED_ADMIN_PHONE?.trim() ?? '';
  const rawPassword = process.env.SEED_ADMIN_PASSWORD ?? '';
  const displayName = (process.env.SEED_ADMIN_NAME?.trim() || 'Quản trị viên Hệ thống').slice(0, 80);

  if (!rawEmail && !rawPhone) {
    throw new Error('Missing SEED_ADMIN_EMAIL or SEED_ADMIN_PHONE environment variable.');
  }
  if (!rawPassword) {
    throw new Error('Missing SEED_ADMIN_PASSWORD environment variable.');
  }

  const email = rawEmail ? normalizeEmail(rawEmail) : null;
  const phone = rawPhone ? normalizePhone(rawPhone) : null;
  validatePassword(rawPassword, phone ?? undefined, rawPhone || undefined, email ?? undefined);

  const db = createDatabase(config.DATABASE_URL);
  try {
    await db.migrate();
    const passwordHash = await hash(rawPassword, passwordOptions);
    const allPermissions = [...ADMIN_PERMISSIONS];

    await db.transaction(async sql => {
      let existingRow: any = null;
      if (email) {
        existingRow = (
          await sql.query(
            'SELECT id, role FROM accounts WHERE LOWER(email) = $1 AND deleted_at IS NULL FOR UPDATE',
            [email],
          )
        ).rows[0];
      }
      if (!existingRow && phone) {
        existingRow = (
          await sql.query(
            'SELECT id, role FROM accounts WHERE phone = $1 AND deleted_at IS NULL FOR UPDATE',
            [phone],
          )
        ).rows[0];
      }

      if (existingRow) {
        if (existingRow.role !== 'admin') {
          throw new Error('Refusing to elevate an existing non-admin account.');
        }
        await sql.query(
          `UPDATE accounts
           SET email = COALESCE($2, email),
               phone = COALESCE($3, phone),
               display_name = $4,
               password_hash = $5,
               permissions = $6,
               phone_verified_at = COALESCE(phone_verified_at, clock_timestamp()),
               locked_at = NULL,
               is_test_account = false
           WHERE id = $1`,
          [existingRow.id, email, phone, displayName, passwordHash, allPermissions],
        );
        await sql.query(
          'UPDATE sessions SET revoked_at = clock_timestamp() WHERE account_id = $1 AND revoked_at IS NULL',
          [existingRow.id],
        );
        console.log(`Updated admin account id=${existingRow.id} (${email ?? phone}).`);
        return;
      }

      const id = randomUUID();
      await sql.query(
        `INSERT INTO accounts(id, phone, email, display_name, password_hash, role, permissions, phone_verified_at, team_approved, is_test_account)
         VALUES($1, $2, $3, $4, $5, 'admin', $6, clock_timestamp(), false, false)`,
        [id, phone, email, displayName, passwordHash, allPermissions],
      );
      console.log(`Created admin account id=${id} (${email ?? phone}).`);
    });
  } finally {
    await db.pool.end();
  }
}

main().catch(error => {
  console.error(error instanceof Error ? error.message : 'Seed admin failed');
  process.exitCode = 1;
});
