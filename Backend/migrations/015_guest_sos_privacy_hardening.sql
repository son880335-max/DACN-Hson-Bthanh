-- 015: Guest mode, Emergency SOS (vital_interest vs consent), BVDLCN 2025 data subject rights,
-- nullable notice request_id (for flood_alert), and append-only audit triggers.

ALTER TABLE relief_requests
  ADD COLUMN IF NOT EXISTS is_emergency boolean NOT NULL DEFAULT false;

ALTER TABLE relief_requests
  ADD COLUMN IF NOT EXISTS legal_basis text NOT NULL DEFAULT 'consent'
  CHECK (legal_basis IN ('consent', 'vital_interest'));

CREATE INDEX IF NOT EXISTS requests_emergency_queue_idx
  ON relief_requests(is_emergency DESC, created_at ASC)
  WHERE stage IN ('waiting', 'accepted');

ALTER TABLE accounts
  ADD COLUMN IF NOT EXISTS consent_withdrawn_at timestamptz,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

ALTER TABLE notices
  ALTER COLUMN request_id DROP NOT NULL;

CREATE OR REPLACE FUNCTION protect_admin_audit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'admin_audit is append only';
END;
$$;

DROP TRIGGER IF EXISTS immutable_admin_audit ON admin_audit;
CREATE TRIGGER immutable_admin_audit
  BEFORE UPDATE OR DELETE ON admin_audit
  FOR EACH ROW EXECUTE FUNCTION protect_admin_audit();

CREATE OR REPLACE FUNCTION protect_access_audit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'access_audit is append only';
END;
$$;

DROP TRIGGER IF EXISTS immutable_access_audit ON access_audit;
CREATE TRIGGER immutable_access_audit
  BEFORE UPDATE OR DELETE ON access_audit
  FOR EACH ROW EXECUTE FUNCTION protect_access_audit();
