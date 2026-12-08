-- Hỗ trợ ảnh hiện trường cho báo cáo khu vực nguy hiểm (GPS + ảnh chụp).

DO $$
DECLARE
  con_name text;
BEGIN
  FOR con_name IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    WHERE t.relname = 'evidence'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) LIKE '%kind%'
  LOOP
    EXECUTE format('ALTER TABLE evidence DROP CONSTRAINT %I', con_name);
  END LOOP;
END $$;

ALTER TABLE evidence
  ADD CONSTRAINT evidence_kind_check
  CHECK (kind IN ('request', 'completion', 'hazard'));

ALTER TABLE flood_hazards
  ADD COLUMN IF NOT EXISTS evidence_ids uuid[] NOT NULL DEFAULT '{}'::uuid[];
