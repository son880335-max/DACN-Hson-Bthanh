-- Chỉ mục hiệu năng cho truy vấn lọc JSONB, sắp xếp khẩn cấp, cảnh báo đẩy và bảo trì ảnh vùng ngập.
CREATE INDEX IF NOT EXISTS requests_stage_created_idx
  ON relief_requests (stage, created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS requests_emergency_created_idx
  ON relief_requests (is_emergency DESC, created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS requests_data_types_gin_idx
  ON relief_requests USING GIN ((data->'types'));

CREATE INDEX IF NOT EXISTS requests_data_urgency_idx
  ON relief_requests ((data->>'urgency'));

CREATE INDEX IF NOT EXISTS device_push_tokens_account_idx
  ON device_push_tokens (account_id);

CREATE INDEX IF NOT EXISTS flood_hazards_evidence_gin_idx
  ON flood_hazards USING GIN (evidence_ids);
