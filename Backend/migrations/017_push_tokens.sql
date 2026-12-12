-- Lưu FCM device push token cho từng tài khoản/thiết bị để gửi thông báo đẩy khi tắt app.
CREATE TABLE IF NOT EXISTS device_push_tokens (
  id UUID PRIMARY KEY,
  account_id UUID NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  token TEXT NOT NULL,
  platform TEXT NOT NULL DEFAULT 'android',
  created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (account_id, token)
);

CREATE INDEX IF NOT EXISTS idx_device_push_tokens_account
  ON device_push_tokens(account_id);
