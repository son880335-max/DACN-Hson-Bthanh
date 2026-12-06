ALTER TABLE relief_requests
  ADD COLUMN IF NOT EXISTS pii_redacted_at timestamptz;

CREATE TABLE IF NOT EXISTS offline_conflict_logs (
  id uuid PRIMARY KEY,
  task_id uuid NOT NULL REFERENCES relief_requests(id),
  rescuer_id uuid NOT NULL REFERENCES accounts(id),
  operation_id uuid NOT NULL,
  action text NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  client_action_at timestamptz,
  conflict_reason text NOT NULL,
  resolution_status text NOT NULL DEFAULT 'pending' CHECK (resolution_status IN ('pending', 'resolved')),
  resolved_by uuid REFERENCES accounts(id),
  resolved_at timestamptz,
  resolution_note text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (rescuer_id, operation_id)
);

CREATE INDEX IF NOT EXISTS offline_conflict_logs_status_idx
  ON offline_conflict_logs(resolution_status, created_at DESC);

