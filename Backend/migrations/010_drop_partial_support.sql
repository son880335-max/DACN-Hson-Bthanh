-- Chủ dự án chốt 05/12/2026: bỏ nghiệp vụ hỗ trợ một phần (BR13, US-082, US-083).
CREATE OR REPLACE FUNCTION notify_dispatch_event() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE notice_text text;
BEGIN
  notice_text := CASE NEW.action
    WHEN 'dispatch.accepted' THEN 'Đội cứu hộ đã tiếp nhận yêu cầu.'
    WHEN 'dispatch.assigned' THEN 'Quản trị đã phân công đội cứu hộ.'
    WHEN 'dispatch.transferred' THEN 'Yêu cầu đã được chuyển sang đội cứu hộ khác.'
    WHEN 'dispatch.returned' THEN 'Đội cứu hộ đã trả nhiệm vụ về chờ tiếp nhận.'
    WHEN 'dispatch.travelling' THEN 'Đội cứu hộ đang di chuyển.'
    WHEN 'dispatch.arrived' THEN 'Đội cứu hộ đã đến nơi.'
  END;
  IF notice_text IS NOT NULL THEN
    INSERT INTO notices(account_id,request_id,kind,message)
      SELECT owner_id,id,NEW.action,notice_text FROM relief_requests
      WHERE (id=NEW.request_id OR primary_request_id=NEW.request_id) AND stage<>'cancelled';
  END IF;
  IF NEW.action='dispatch.returned' THEN
    INSERT INTO notices(account_id,request_id,kind,message)
      SELECT id,NEW.request_id,NEW.action,'Một đội đã trả nhiệm vụ. Mở yêu cầu để xem lý do.'
      FROM accounts WHERE role='admin' AND locked_at IS NULL AND 'requests:read'=ANY(permissions);
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION check_linked_request_edit() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE primary_stage text;
BEGIN
  IF OLD.primary_request_id IS NOT NULL AND (NEW.stage='cancelled' OR NEW.data IS DISTINCT FROM OLD.data) THEN
    SELECT stage INTO primary_stage FROM relief_requests WHERE id=OLD.primary_request_id FOR UPDATE;
    IF primary_stage <> 'waiting' THEN
      RAISE EXCEPTION 'linked request is being handled' USING ERRCODE='P3101';
    END IF;
    NEW.primary_request_id := NULL;
  END IF;
  RETURN NEW;
END;
$$;

