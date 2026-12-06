-- 016: Auto-verify emergency SOS for immediate rescue visibility and default requirePin=false for SMS fallback.

UPDATE relief_requests
SET verification = 'valid', updated_at = clock_timestamp()
WHERE stage = 'waiting' AND is_emergency = true AND verification = 'pending';

UPDATE system_settings
SET value = jsonb_set(value, '{requirePin}', 'false'::jsonb), updated_at = clock_timestamp()
WHERE key = 'sms_settings' AND COALESCE((value->>'requirePin')::boolean, true) = true;

