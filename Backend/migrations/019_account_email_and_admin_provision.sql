-- 019: Hỗ trợ đăng nhập quản trị bằng email và cấp tài khoản trực tiếp từ quản trị viên.

ALTER TABLE accounts
  ADD COLUMN IF NOT EXISTS email text;

ALTER TABLE accounts
  ALTER COLUMN phone DROP NOT NULL;

ALTER TABLE accounts
  DROP CONSTRAINT IF EXISTS accounts_phone_or_email_check;

ALTER TABLE accounts
  ADD CONSTRAINT accounts_phone_or_email_check
  CHECK (deleted_at IS NOT NULL OR phone IS NOT NULL OR email IS NOT NULL);

ALTER TABLE accounts
  DROP CONSTRAINT IF EXISTS accounts_non_admin_requires_phone_check;

ALTER TABLE accounts
  ADD CONSTRAINT accounts_non_admin_requires_phone_check
  CHECK (deleted_at IS NOT NULL OR role = 'admin' OR phone IS NOT NULL);

CREATE UNIQUE INDEX IF NOT EXISTS accounts_email_unique_idx
  ON accounts (LOWER(email))
  WHERE email IS NOT NULL AND deleted_at IS NULL;
