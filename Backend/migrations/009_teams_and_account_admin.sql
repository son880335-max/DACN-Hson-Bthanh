CREATE TABLE rescue_teams (
  account_id uuid PRIMARY KEY REFERENCES accounts(id),
  team_name text NOT NULL,
  leader_name text NOT NULL,
  leader_id_number text NOT NULL DEFAULT '',
  contact_phone text NOT NULL,
  province text NOT NULL,
  communes text[] NOT NULL DEFAULT '{}',
  member_count integer NOT NULL DEFAULT 1 CHECK (member_count >= 1 AND member_count <= 500),
  vehicles text NOT NULL DEFAULT '',
  supplies text NOT NULL DEFAULT '',
  capabilities text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'suspended')),
  review_reason text NOT NULL DEFAULT '',
  reviewed_by uuid REFERENCES accounts(id),
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX rescue_teams_status_idx ON rescue_teams(status, created_at DESC);

CREATE TABLE team_documents (
  id uuid PRIMARY KEY,
  team_id uuid NOT NULL REFERENCES rescue_teams(account_id) ON DELETE CASCADE,
  title text NOT NULL,
  original_name text NOT NULL,
  mime_type text NOT NULL CHECK (mime_type IN ('application/pdf', 'image/jpeg', 'image/png')),
  storage_key text NOT NULL UNIQUE,
  sha256 text NOT NULL,
  byte_length bigint NOT NULL CHECK (byte_length > 0 AND byte_length <= 52428800),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX team_documents_team_idx ON team_documents(team_id, created_at ASC);

CREATE TABLE admin_audit (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_id uuid NOT NULL REFERENCES accounts(id),
  target_account_id uuid NOT NULL REFERENCES accounts(id),
  action text NOT NULL,
  reason text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX admin_audit_target_idx ON admin_audit(target_account_id, id DESC);

