ALTER TABLE accounts
  ADD COLUMN IF NOT EXISTS sms_pin_salt text,
  ADD COLUMN IF NOT EXISTS sms_pin_hash text;

INSERT INTO system_settings(key, value)
VALUES (
  'sms_settings',
  '{"maxPerHour":3,"maxPerDay":10,"requirePin":true,"gatewayPhone":"","webhookEnabled":true}'::jsonb
)
ON CONFLICT (key) DO NOTHING;

CREATE TABLE sms_messages (
  id uuid PRIMARY KEY,
  direction text NOT NULL CHECK (direction IN ('inbound', 'outbound')),
  phone text NOT NULL,
  body text NOT NULL,
  status text NOT NULL CHECK (status IN ('received', 'processed', 'pending_review', 'rejected', 'sent')),
  error_code text NOT NULL DEFAULT '',
  error_reason text NOT NULL DEFAULT '',
  parsed_payload jsonb,
  request_id uuid REFERENCES relief_requests(id),
  resolved_by uuid REFERENCES accounts(id),
  resolved_at timestamptz,
  resolution_note text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX sms_messages_phone_idx
  ON sms_messages(phone, direction, created_at DESC);

CREATE INDEX sms_messages_status_idx
  ON sms_messages(status, created_at DESC);

