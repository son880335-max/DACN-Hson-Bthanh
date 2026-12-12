CREATE TABLE otp_challenges (
  id uuid PRIMARY KEY,
  phone text NOT NULL,
  purpose text NOT NULL CHECK (purpose IN ('register', 'reset_password')),
  code_salt text NOT NULL,
  code_hash text NOT NULL,
  expires_at timestamptz NOT NULL,
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  max_attempts integer NOT NULL DEFAULT 5 CHECK (max_attempts > 0),
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX otp_challenges_lookup_idx
  ON otp_challenges(phone, purpose, created_at DESC);

CREATE TABLE system_settings (
  key text PRIMARY KEY,
  value jsonb NOT NULL,
  updated_by uuid REFERENCES accounts(id),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

INSERT INTO system_settings(key, value)
VALUES (
  'otp_limits',
  '{"maxSendsPerHour":5,"maxSendsPerDay":15,"resendCooldownSeconds":60,"ttlMinutes":5,"maxVerifyAttempts":5}'::jsonb
)
ON CONFLICT (key) DO NOTHING;

