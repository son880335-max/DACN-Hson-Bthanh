-- Sprint 5: Hoàn thành nhiệm vụ (BR14), phản hồi người dân (BR16), tùy chọn thông báo (US-094),
-- phân quyền quản trị (US-096) và danh mục động (US-110).

ALTER TABLE evidence
  ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'request'
  CHECK (kind IN ('request', 'completion'));

ALTER TABLE accounts
  ADD COLUMN IF NOT EXISTS notification_preferences jsonb NOT NULL
  DEFAULT '{"requestUpdates":true,"needsInfoAlerts":true,"taskChanges":true,"floodAlerts":true}'::jsonb;

CREATE TABLE IF NOT EXISTS rescue_outcomes (
  request_id uuid PRIMARY KEY REFERENCES relief_requests(id) ON DELETE CASCADE,
  assignment_id uuid REFERENCES assignments(id) ON DELETE SET NULL,
  rescuer_id uuid NOT NULL REFERENCES accounts(id),
  people_reached integer CHECK (people_reached IS NULL OR (people_reached >= 0 AND people_reached <= 5000)),
  delivered_items jsonb NOT NULL DEFAULT '[]'::jsonb,
  notes text NOT NULL DEFAULT '',
  completed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS request_feedback (
  id uuid PRIMARY KEY,
  request_id uuid UNIQUE NOT NULL REFERENCES relief_requests(id) ON DELETE CASCADE,
  citizen_id uuid NOT NULL REFERENCES accounts(id),
  confirmed_received boolean NOT NULL DEFAULT true,
  rating integer CHECK (rating IS NULL OR (rating >= 1 AND rating <= 5)),
  comment text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX IF NOT EXISTS idx_rescue_outcomes_rescuer ON rescue_outcomes (rescuer_id, completed_at DESC);
CREATE INDEX IF NOT EXISTS idx_evidence_request_kind ON evidence (request_id, kind);
CREATE INDEX IF NOT EXISTS idx_assignments_rescuer_ended ON assignments (rescuer_id, ended_at DESC);

INSERT INTO system_settings(key, value)
VALUES (
  'catalogs',
  '{"reliefTypes":["Sơ tán","Thực phẩm","Nước uống","Thuốc men","Cứu hộ"],"urgencyLevels":["Khẩn cấp","Cao","Trung bình"]}'::jsonb
)
ON CONFLICT (key) DO NOTHING;

-- Chỉ nâng cấp bộ quyền mặc định cho tài khoản quản trị thử nghiệm cũ để không tự nâng quyền tài khoản thật.
UPDATE accounts
SET permissions = ARRAY[
  'requests:read',
  'requests:review',
  'teams:manage',
  'accounts:manage',
  'settings:manage',
  'audit:read',
  'reports:export'
]
WHERE role = 'admin'
  AND is_test_account = true
  AND permissions = ARRAY['requests:read', 'requests:review'];

