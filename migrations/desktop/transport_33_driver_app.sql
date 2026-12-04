-- =====================================================================
--  SCHOOL TRANSPORT - the crew app (FIT Transport Crew), part 1:
--  sign-in, phones and the day's trips  (docs/DRIVER_APP_DESIGN.md)
--
--  Drivers, conductors and attenders (public.tr_staff) sign in to the
--  Android crew app with their mobile number and a password the office
--  sets (Transport -> Transport Staff), or with an SMS OTP.
--
--    public.tr_staff_login   the app password (bcrypt), wrong tries and the
--                            15-minute lock after 5 of them, must-change
--    public.tr_app_device    each phone a crew member signs in on; the office
--                            can remove one, which ends its sessions
--    public.tr_crew_session  30-day crew sessions (token kept as sha256).
--                            Deliberately NOT public.app_session: that table
--                            feeds session_context() and app_pre_request(),
--                            whose row security gives a session with a school
--                            and no parent the whole school's data. A crew
--                            token opens only the tr_crew_* functions below.
--    public.tr_crew_otp      SMS OTPs, as public.parent_otp
--
--  Crew functions (public, any client; the token is the check):
--    tr_crew_login(mobile, password, device)      -> {status, token, ...}
--    tr_crew_login_otp(mobile, otp, device)       -> {status, token, ...}
--    tr_crew_set_password(token, old, new)
--    tr_crew_refresh(token), tr_crew_logout(token), tr_crew_me(token)
--    tr_crew_trips(token, date)  the day's trips the crew member is on
--    tr_crew_enums()             the status / code lists, for the app's enums
--  Edge Function crew-otp only (service_role):
--    crew_otp_issue(mobile), crew_otp_cancel(mobile)
--  Desktop (menu Transport Staff):
--    tr_staff_app_access(token, staff_id), tr_staff_app_password_set(token, row),
--    tr_staff_app_device_set(token, row)
--
--  Sign-in and OTP return a status instead of raising, so a wrong password
--  or OTP is counted (a raise would roll the count back). The other crew
--  functions raise 'CODE: message' (SESSION_REVOKED, WRONG_PASSWORD, ...).
--
--  Safe to run again.
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.tr_staff_login (
  staff_id       BIGINT       PRIMARY KEY REFERENCES public.tr_staff(staff_id),
  inst_id        BIGINT       NOT NULL,
  password_hash  TEXT,
  must_change    BOOLEAN      NOT NULL DEFAULT true,
  wrong_tries    SMALLINT     NOT NULL DEFAULT 0,
  locked_until   TIMESTAMPTZ,
  last_login_at  TIMESTAMPTZ,
  created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
  created_by     BIGINT,
  updated_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
  updated_by     BIGINT
);

CREATE TABLE IF NOT EXISTS public.tr_app_device (
  app_device_id  BIGINT       GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  inst_id        BIGINT       NOT NULL,
  staff_id       BIGINT       NOT NULL REFERENCES public.tr_staff(staff_id),
  device_uid     VARCHAR(100) NOT NULL,
  platform       VARCHAR(8)   NOT NULL,
  model          VARCHAR(80),
  os_version     VARCHAR(20),
  app_version    VARCHAR(20),
  push_token     TEXT,
  gps_device_id  BIGINT       REFERENCES public.tr_gps_device(device_id),
  is_active      BOOLEAN      NOT NULL DEFAULT true,
  revoked_at     TIMESTAMPTZ,
  revoked_by     BIGINT,
  last_seen_at   TIMESTAMPTZ,
  created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
  CONSTRAINT uq_app_device UNIQUE (staff_id, device_uid)
);
ALTER TABLE public.tr_app_device
  DROP CONSTRAINT IF EXISTS ck_app_device_platform,
  ADD CONSTRAINT ck_app_device_platform CHECK (platform IN ('ANDROID','IOS','WINDOWS'));

CREATE TABLE IF NOT EXISTS public.tr_crew_session (
  token_hash     TEXT         PRIMARY KEY,
  staff_id       BIGINT       NOT NULL REFERENCES public.tr_staff(staff_id),
  inst_id        BIGINT       NOT NULL,
  app_device_id  BIGINT       NOT NULL REFERENCES public.tr_app_device(app_device_id),
  via            VARCHAR(8)   NOT NULL,
  created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
  last_seen_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
  expires_at     TIMESTAMPTZ  NOT NULL DEFAULT now() + interval '30 days',
  revoked        BOOLEAN      NOT NULL DEFAULT false,
  revoked_at     TIMESTAMPTZ,
  revoked_reason TEXT
);
ALTER TABLE public.tr_crew_session
  DROP CONSTRAINT IF EXISTS ck_crew_session_via,
  ADD CONSTRAINT ck_crew_session_via CHECK (via IN ('PASSWORD','OTP'));
CREATE INDEX IF NOT EXISTS ix_crew_session_staff ON public.tr_crew_session (staff_id) WHERE NOT revoked;

CREATE TABLE IF NOT EXISTS public.tr_crew_otp (
  mobile         TEXT         PRIMARY KEY,
  otp_hash       TEXT,
  issued_at      TIMESTAMPTZ,
  expires_at     TIMESTAMPTZ,
  wrong_tries    INTEGER      NOT NULL DEFAULT 0,
  window_start   TIMESTAMPTZ,
  sends          INTEGER      NOT NULL DEFAULT 0
);

CREATE OR REPLACE TRIGGER trg_tr_staff_login_upd
  BEFORE UPDATE ON public.tr_staff_login
  FOR EACH ROW EXECUTE FUNCTION transport_core.fn_set_updated_at();

-- Only the functions below read or write them.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tr_staff_login','tr_app_device','tr_crew_session','tr_crew_otp'] LOOP
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 2. Helpers
-- ---------------------------------------------------------------------
-- The last 10 digits of a mobile number ('+91 98765-43210' -> '9876543210').
CREATE OR REPLACE FUNCTION transport_core._mobile10(p text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT right(regexp_replace(COALESCE(p, ''), '\D', '', 'g'), 10)
$$;

-- The crew member with this mobile who may use the app (Active or On leave).
-- 0 when none, -1 when more than one (each person needs their own number).
CREATE OR REPLACE FUNCTION transport_core._crew_staff_by_mobile(p_mobile text)
RETURNS bigint LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v_m text := transport_core._mobile10(p_mobile); v_ids bigint[];
BEGIN
  IF length(v_m) <> 10 THEN RETURN 0; END IF;
  SELECT array_agg(staff_id) INTO v_ids FROM public.tr_staff
   WHERE transport_core._mobile10(mobile) = v_m AND status IN ('ACTIVE', 'ON_LEAVE');
  IF v_ids IS NULL THEN RETURN 0; END IF;
  IF cardinality(v_ids) > 1 THEN RETURN -1; END IF;
  RETURN v_ids[1];
END $$;

-- The school's active checklist items (transport_35), in order; none
-- before that file has run.
CREATE OR REPLACE FUNCTION transport_core._crew_checklist_items(p_inst bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v jsonb;
BEGIN
  IF to_regclass('public.tr_checklist_item') IS NULL THEN RETURN '[]'::jsonb; END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('item_id', i.item_id, 'phase', i.phase, 'item_code', i.item_code,
           'item_text', i.item_text, 'applies_to', i.applies_to, 'for_role', i.for_role, 'is_mandatory', i.is_mandatory,
           'needs_photo', i.needs_photo, 'sort_order', i.sort_order) ORDER BY i.phase DESC, i.sort_order, i.item_id), '[]'::jsonb)
    INTO v FROM public.tr_checklist_item i WHERE i.inst_id = p_inst AND i.is_active;
  RETURN v;
END $$;

-- What the app shows about the signed-in crew member.
CREATE OR REPLACE FUNCTION transport_core._crew_me(p_staff_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT jsonb_build_object(
    'staff_id', f.staff_id, 'full_name', f.full_name, 'staff_code', f.staff_code, 'staff_type', f.staff_type,
    'mobile', f.mobile, 'photo_url', f.photo_url, 'status', f.status,
    'licence_number', f.license_number, 'licence_valid_till', f.license_valid_till,
    'school', jsonb_build_object('ins_id', i.ins_id, 'name', i.insname, 'short_name', i.inshortname),
    'today', transport_core._today(), 'server_time', now(),
    'has_password', COALESCE(l.password_hash IS NOT NULL, false),
    'must_change', COALESCE(l.must_change, true),
    -- the app rules of transport_35 too; to_jsonb, so this file runs before 35 adds them
    'settings', COALESCE((SELECT jsonb_strip_nulls(jsonb_build_object(
        'gps_ping_interval_sec', s.gps_ping_interval_sec, 'eta_alert_minutes', s.eta_alert_minutes,
        'school_latitude', s.school_latitude, 'school_longitude', s.school_longitude,
        'school_geofence_m', s.school_geofence_m, 'default_geofence_m', s.default_geofence_m,
        'overspeed_kmph', s.overspeed_kmph,
        'require_odometer_photo', to_jsonb(s)->'require_odometer_photo', 'max_trip_km', to_jsonb(s)->'max_trip_km',
        'odometer_tolerance_km', to_jsonb(s)->'odometer_tolerance_km', 'trip_start_early_min', to_jsonb(s)->'trip_start_early_min',
        'require_pre_trip_checklist', to_jsonb(s)->'require_pre_trip_checklist',
        'require_child_check_on_close', to_jsonb(s)->'require_child_check_on_close',
        'transport_incharge_mobile', to_jsonb(s)->'transport_incharge_mobile',
        -- transport_36: riders who are not on the trip's list
        'allow_other_vehicle_riders', to_jsonb(s)->'allow_other_vehicle_riders',
        'allow_non_enrolled_riders', to_jsonb(s)->'allow_non_enrolled_riders'))
      FROM public.tr_settings s WHERE s.inst_id = f.inst_id), '{}'::jsonb),
    -- the school's checklist (transport_35): active items, in order
    'checklist_items', transport_core._crew_checklist_items(f.inst_id))
    FROM public.tr_staff f
    LEFT JOIN public.institution i ON i.ins_id = f.inst_id
    LEFT JOIN public.tr_staff_login l ON l.staff_id = f.staff_id
   WHERE f.staff_id = p_staff_id
$$;

-- A new 30-day session on this phone. The phone is registered (or its model
-- and app version refreshed); a phone the office removed gets DEVICE_REVOKED.
CREATE OR REPLACE FUNCTION transport_core._crew_session_new(p_staff_id bigint, p_device jsonb, p_via text)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE f public.tr_staff; d public.tr_app_device; v_uid text; v_plat text; v_token text; v_exp timestamptz;
BEGIN
  SELECT * INTO f FROM public.tr_staff WHERE staff_id = p_staff_id;
  v_uid := NULLIF(btrim(COALESCE(p_device->>'device_uid', '')), '');
  v_plat := upper(COALESCE(NULLIF(btrim(p_device->>'platform'), ''), 'ANDROID'));
  IF v_uid IS NULL OR length(v_uid) > 100 OR v_plat NOT IN ('ANDROID', 'IOS', 'WINDOWS') THEN
    RETURN jsonb_build_object('status', 'BAD_DEVICE', 'message', 'This phone could not be identified. Update the app and try again.');
  END IF;
  SELECT * INTO d FROM public.tr_app_device WHERE staff_id = p_staff_id AND device_uid = v_uid;
  IF FOUND AND NOT d.is_active THEN
    RETURN jsonb_build_object('status', 'DEVICE_REVOKED',
      'message', 'The transport office has removed this phone from your login. Ask them to allow it again.');
  END IF;
  INSERT INTO public.tr_app_device AS a (inst_id, staff_id, device_uid, platform, model, os_version, app_version, last_seen_at)
  VALUES (f.inst_id, p_staff_id, v_uid, v_plat, left(p_device->>'model', 80), left(p_device->>'os_version', 20),
          left(p_device->>'app_version', 20), now())
  ON CONFLICT (staff_id, device_uid) DO UPDATE
     SET platform = EXCLUDED.platform, model = COALESCE(EXCLUDED.model, a.model),
         os_version = COALESCE(EXCLUDED.os_version, a.os_version),
         app_version = COALESCE(EXCLUDED.app_version, a.app_version), last_seen_at = now()
  RETURNING * INTO d;
  v_token := encode(gen_random_bytes(32), 'hex');
  v_exp := now() + interval '30 days';
  INSERT INTO public.tr_crew_session (token_hash, staff_id, inst_id, app_device_id, via, expires_at)
  VALUES (encode(digest(v_token, 'sha256'), 'hex'), p_staff_id, f.inst_id, d.app_device_id, p_via, v_exp);
  UPDATE public.tr_staff_login SET last_login_at = now(), wrong_tries = 0, locked_until = NULL
   WHERE staff_id = p_staff_id;
  RETURN jsonb_build_object('status', 'OK', 'token', v_token, 'expires_at', v_exp, 'app_device_id', d.app_device_id,
    'via', p_via, 'me', transport_core._crew_me(p_staff_id));
END $$;

-- The crew session behind a token. Anything wrong (unknown, signed out,
-- expired, phone removed, staff relieved or suspended) is SESSION_REVOKED:
-- the app then signs out and clears what it keeps.
CREATE OR REPLACE FUNCTION transport_core._crew_ctx(
  p_token text, OUT staff_id bigint, OUT ins bigint, OUT app_device_id bigint, OUT via text, OUT session_hash text)
RETURNS record LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
#variable_conflict use_column
DECLARE s record; v_hash text;
BEGIN
  IF p_token IS NULL OR length(p_token) < 32 THEN
    RAISE EXCEPTION 'SESSION_REVOKED: Please sign in again.' USING ERRCODE = 'P0001';
  END IF;
  v_hash := encode(digest(p_token, 'sha256'), 'hex');
  SELECT cs.staff_id AS sid, cs.inst_id AS iid, cs.app_device_id AS did, cs.via AS v, cs.revoked AS rv,
         cs.expires_at AS ex, cs.last_seen_at AS seen, d.is_active AS dev_ok, f.status AS fst
    INTO s
    FROM public.tr_crew_session cs
    JOIN public.tr_app_device d ON d.app_device_id = cs.app_device_id
    JOIN public.tr_staff f ON f.staff_id = cs.staff_id
   WHERE cs.token_hash = v_hash;
  IF NOT FOUND OR s.rv OR s.ex <= now() OR NOT s.dev_ok OR s.fst NOT IN ('ACTIVE', 'ON_LEAVE') THEN
    RAISE EXCEPTION 'SESSION_REVOKED: Please sign in again.' USING ERRCODE = 'P0001';
  END IF;
  IF s.seen < now() - interval '1 minute' THEN
    UPDATE public.tr_crew_session SET last_seen_at = now() WHERE token_hash = v_hash;
    UPDATE public.tr_app_device SET last_seen_at = now() WHERE app_device_id = s.did;
  END IF;
  staff_id := s.sid; ins := s.iid; app_device_id := s.did; via := s.v; session_hash := v_hash;
END $$;

-- ---------------------------------------------------------------------
-- 3. Crew sign-in
-- ---------------------------------------------------------------------
-- {status: OK | INVALID_LOGIN | NO_PASSWORD | LOCKED | MULTIPLE_STAFF |
--  DEVICE_REVOKED | BAD_DEVICE, message, ...} ; OK adds token, expires_at,
-- me. 5 wrong passwords lock the login for 15 minutes (an OTP still works).
CREATE OR REPLACE FUNCTION transport_core.crew_login(p_mobile text, p_password text, p_device jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE v_id bigint; l public.tr_staff_login; v_left integer;
BEGIN
  v_id := transport_core._crew_staff_by_mobile(p_mobile);
  IF v_id = -1 THEN
    RETURN jsonb_build_object('status', 'MULTIPLE_STAFF',
      'message', 'This mobile number belongs to more than one staff record. Ask the transport office.');
  END IF;
  IF v_id = 0 THEN
    RETURN jsonb_build_object('status', 'INVALID_LOGIN', 'message', 'Wrong mobile number or password.');
  END IF;
  SELECT * INTO l FROM public.tr_staff_login WHERE staff_id = v_id FOR UPDATE;
  IF NOT FOUND OR l.password_hash IS NULL THEN
    RETURN jsonb_build_object('status', 'NO_PASSWORD',
      'message', 'Your app password is not set yet. Sign in with an OTP, or ask the transport office.');
  END IF;
  IF l.locked_until > now() THEN
    RETURN jsonb_build_object('status', 'LOCKED', 'locked_until', l.locked_until,
      'message', format('Too many wrong passwords. Try again after %s, or sign in with an OTP.',
                        to_char(l.locked_until AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM')));
  END IF;
  IF l.password_hash IS DISTINCT FROM crypt(COALESCE(p_password, ''), l.password_hash) THEN
    UPDATE public.tr_staff_login
       SET wrong_tries = CASE WHEN wrong_tries + 1 >= 5 THEN 0 ELSE wrong_tries + 1 END,
           locked_until = CASE WHEN wrong_tries + 1 >= 5 THEN now() + interval '15 minutes' END
     WHERE staff_id = v_id
     RETURNING CASE WHEN locked_until IS NULL THEN 5 - wrong_tries ELSE 0 END INTO v_left;
    RETURN jsonb_build_object('status', CASE WHEN v_left = 0 THEN 'LOCKED' ELSE 'INVALID_LOGIN' END, 'tries_left', v_left,
      'message', CASE WHEN v_left = 0 THEN 'Too many wrong passwords. Try again in 15 minutes, or sign in with an OTP.'
                      ELSE 'Wrong mobile number or password.' END);
  END IF;
  RETURN transport_core._crew_session_new(v_id, p_device, 'PASSWORD');
END $$;

-- The SMS OTP, for the Edge Function crew-otp: {status: READY, otp, to,
-- sms} or NOT_FOUND | WAIT (wait_seconds) | LIMIT | NOT_SET. Same SMS account
-- and limits as the parents' OTP (one per 25 seconds, 5 an hour, 5 minutes).
CREATE OR REPLACE FUNCTION public.crew_otp_issue(p_mobile text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE v_m text := transport_core._mobile10(p_mobile); r public.tr_crew_otp; v_otp text; v_sms jsonb;
BEGIN
  IF transport_core._crew_staff_by_mobile(v_m) <= 0 THEN
    RETURN jsonb_build_object('status', 'NOT_FOUND');
  END IF;
  SELECT decrypted_secret::jsonb INTO v_sms FROM vault.decrypted_secrets WHERE name = 'parent_sms_gateway' LIMIT 1;
  IF v_sms IS NULL THEN RETURN jsonb_build_object('status', 'NOT_SET'); END IF;
  INSERT INTO public.tr_crew_otp (mobile) VALUES (v_m) ON CONFLICT (mobile) DO NOTHING;
  SELECT * INTO r FROM public.tr_crew_otp WHERE mobile = v_m FOR UPDATE;
  IF r.issued_at IS NOT NULL AND r.issued_at > now() - interval '25 seconds' THEN
    RETURN jsonb_build_object('status', 'WAIT',
      'wait_seconds', GREATEST(1, ceil(extract(epoch FROM r.issued_at + interval '25 seconds' - now()))::int));
  END IF;
  IF r.window_start IS NULL OR r.window_start < now() - interval '1 hour' THEN
    r.window_start := now(); r.sends := 0;
  END IF;
  IF r.sends >= 5 THEN RETURN jsonb_build_object('status', 'LIMIT'); END IF;
  v_otp := (100000 + (('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 900000))::text;
  UPDATE public.tr_crew_otp
     SET otp_hash = crypt(v_otp, gen_salt('bf', 8)), issued_at = now(), expires_at = now() + interval '5 minutes',
         wrong_tries = 0, window_start = r.window_start, sends = r.sends + 1
   WHERE mobile = v_m;
  RETURN jsonb_build_object('status', 'READY', 'otp', v_otp, 'to', v_m, 'sms', v_sms);
END $$;

-- The SMS could not be sent: forget the OTP and give the send back.
CREATE OR REPLACE FUNCTION public.crew_otp_cancel(p_mobile text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
  UPDATE public.tr_crew_otp SET otp_hash = NULL, issued_at = NULL, expires_at = NULL, sends = GREATEST(sends - 1, 0)
   WHERE mobile = transport_core._mobile10(p_mobile);
$$;

-- {status: OK | OTP_WRONG (tries_left) | OTP_EXPIRED | OTP_LOCKED |
--  NOT_FOUND | MULTIPLE_STAFF | DEVICE_REVOKED | BAD_DEVICE, message}.
-- 5 wrong OTPs end that OTP (ask for a new one). OK also says whether a
-- password must be set now (none yet, or the office asked for a change).
CREATE OR REPLACE FUNCTION transport_core.crew_login_otp(p_mobile text, p_otp text, p_device jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE v_m text := transport_core._mobile10(p_mobile); v_id bigint; r public.tr_crew_otp; v_out jsonb;
BEGIN
  v_id := transport_core._crew_staff_by_mobile(v_m);
  IF v_id = -1 THEN
    RETURN jsonb_build_object('status', 'MULTIPLE_STAFF',
      'message', 'This mobile number belongs to more than one staff record. Ask the transport office.');
  END IF;
  IF v_id = 0 THEN
    RETURN jsonb_build_object('status', 'NOT_FOUND', 'message', 'This mobile number is not registered for the crew app.');
  END IF;
  SELECT * INTO r FROM public.tr_crew_otp WHERE mobile = v_m FOR UPDATE;
  IF NOT FOUND OR r.otp_hash IS NULL THEN
    RETURN jsonb_build_object('status', 'OTP_EXPIRED', 'message', 'Ask for a new OTP.');
  END IF;
  IF r.expires_at <= now() THEN
    UPDATE public.tr_crew_otp SET otp_hash = NULL WHERE mobile = v_m;
    RETURN jsonb_build_object('status', 'OTP_EXPIRED', 'message', 'The OTP has expired. Ask for a new one.');
  END IF;
  IF r.otp_hash IS DISTINCT FROM crypt(COALESCE(btrim(p_otp), ''), r.otp_hash) THEN
    IF r.wrong_tries + 1 >= 5 THEN
      UPDATE public.tr_crew_otp SET otp_hash = NULL, wrong_tries = 0 WHERE mobile = v_m;
      RETURN jsonb_build_object('status', 'OTP_LOCKED', 'message', 'Too many wrong OTPs. Ask for a new one.');
    END IF;
    UPDATE public.tr_crew_otp SET wrong_tries = wrong_tries + 1 WHERE mobile = v_m;
    RETURN jsonb_build_object('status', 'OTP_WRONG', 'tries_left', 4 - r.wrong_tries, 'message', 'Wrong OTP.');
  END IF;
  v_out := transport_core._crew_session_new(v_id, p_device, 'OTP');
  IF v_out->>'status' = 'OK' THEN
    UPDATE public.tr_crew_otp SET otp_hash = NULL, wrong_tries = 0 WHERE mobile = v_m;
    v_out := v_out || jsonb_build_object('must_set_password',
      NOT EXISTS (SELECT 1 FROM public.tr_staff_login l WHERE l.staff_id = v_id AND l.password_hash IS NOT NULL AND NOT l.must_change));
  END IF;
  RETURN v_out;
END $$;

-- The crew member sets their own password. The current one is asked for,
-- except right after an OTP sign-in. 6 to 64 letters. Every other session
-- of the crew member is ended (the phone that set it stays signed in).
CREATE OR REPLACE FUNCTION transport_core.crew_set_password(p_token text, p_old text, p_new text)
RETURNS void LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; l public.tr_staff_login;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  IF p_new IS NULL OR length(p_new) < 6 OR length(p_new) > 64 THEN
    RAISE EXCEPTION 'WEAK_PASSWORD: The password needs 6 to 64 letters or digits.' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO l FROM public.tr_staff_login WHERE staff_id = c.staff_id FOR UPDATE;
  IF FOUND AND l.password_hash IS NOT NULL AND c.via <> 'OTP'
     AND l.password_hash IS DISTINCT FROM crypt(COALESCE(p_old, ''), l.password_hash) THEN
    RAISE EXCEPTION 'WRONG_PASSWORD: The current password is wrong.' USING ERRCODE = 'P0001';
  END IF;
  INSERT INTO public.tr_staff_login AS x (staff_id, inst_id, password_hash, must_change, created_by)
  VALUES (c.staff_id, c.ins, crypt(p_new, gen_salt('bf', 8)), false, NULL)
  ON CONFLICT (staff_id) DO UPDATE
     SET password_hash = EXCLUDED.password_hash, must_change = false, wrong_tries = 0, locked_until = NULL;
  UPDATE public.tr_crew_session SET revoked = true, revoked_at = now(), revoked_reason = 'password changed'
   WHERE staff_id = c.staff_id AND NOT revoked AND token_hash <> c.session_hash;
END $$;

-- Keeps the session going: 30 more days from now.
CREATE OR REPLACE FUNCTION transport_core.crew_refresh(p_token text)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_exp timestamptz := now() + interval '30 days';
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  UPDATE public.tr_crew_session SET expires_at = v_exp WHERE token_hash = c.session_hash;
  RETURN jsonb_build_object('expires_at', v_exp, 'me', transport_core._crew_me(c.staff_id));
END $$;

-- Signs this phone out. Quiet when the session has already ended.
CREATE OR REPLACE FUNCTION transport_core.crew_logout(p_token text)
RETURNS void LANGUAGE sql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
  UPDATE public.tr_crew_session SET revoked = true, revoked_at = now(), revoked_reason = 'signed out'
   WHERE token_hash = encode(digest(COALESCE(p_token, ''), 'sha256'), 'hex') AND NOT revoked;
$$;

CREATE OR REPLACE FUNCTION transport_core.crew_me(p_token text)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  RETURN transport_core._crew_me(c.staff_id);
END $$;

-- ---------------------------------------------------------------------
-- 4. The day's trips of the crew member
-- ---------------------------------------------------------------------
-- {trip_date, today, server_time, trips: [{trip_id, trip_date, direction,
--  status, planned_start_at, planned_end_at, actual_start_at, actual_end_at,
--  start_odometer_km, end_odometer_km, cancel_reason, updated_at,
--  status_reason_code, running_km, start/end_odometer_photo_url,
--  started/ended_by_staff_id, vehicle_odometer_km (the vehicle's last
--  reading), my_check_in_at, checklist: [{item_id, result, remarks,
--  checked_at}] (those of transport_35),
--  schedule_code, schedule_name, route_id, route_code, route_name,
--  vehicle_id, vehicle_code, registration_no, capacity, has_gps,
--  tracking_mode (HARDWARE_GPS, MOBILE_GPS, NONE; transport_39),
--  my_roles: [DRIVER, ...], crew: [{staff_id, full_name, duty_role,
--  is_substitute, mobile}], students_expected, students_total, boarded,
--  staff_expected, replaces_trip_id, replaces_vehicle_code,
--  stops: [{stop_id, visit_seq, stop_name, landmark, latitude, longitude,
--  planned_at, actual_arrival_at, status, expected_students,
--  arrival_source}],
--  the riders, for the roster with no signal (transport_36):
--  students: [{trip_student_id, rider_uuid, enrollment_id, student_id,
--  adm_no, name, class, stop_id, status, rider_type, extra_reason,
--  boarded_at, alighted_at, handed_over_to, handover_relation,
--  marked_client_at, told_before (the parents told the school: a day
--  exception)}], staff_riders: [{enrollment_id, staf_id, emp_code, name,
--  designation, stop_id, status, boarded_at, alighted_at, marked_client_at,
--  is_extra}], each in the order of the stops}]}
-- Only trips the crew member is on (tr_trip_staff), any status.
CREATE OR REPLACE FUNCTION transport_core.crew_trips(p_token text, p_date date)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_sch text; v_out jsonb; v_date date := COALESCE(p_date, transport_core._today()); v_app text;
  v_stu text; v_mast text; v_staff text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_sch := transport_core._date_year(c.ins::integer, v_date);
  -- the names of the riders: the school app's students and staff of that year
  SELECT iy.iyrschema INTO v_app FROM public.institutionyear iy
   WHERE iy.ins_id = c.ins AND transport_core.year_schema(iy.yrlabel) = v_sch ORDER BY iy.yrlabel DESC LIMIT 1;
  v_stu := CASE WHEN v_app IS NOT NULL AND to_regclass(format('%I.students', v_app)) IS NOT NULL THEN format('%I.students', v_app)
                ELSE '(SELECT NULL::bigint AS stu_id, NULL::text AS stuadmno, NULL::text AS stuname, NULL::text AS stuclass)' END;
  v_mast := CASE WHEN v_app IS NOT NULL AND to_regclass(format('%I.staffmast', v_app)) IS NOT NULL THEN format('%I.staffmast', v_app)
                 ELSE '(SELECT NULL::numeric AS staf_id, NULL::text AS emp_code, NULL::text AS stafname, NULL::text AS designation)' END;
  v_staff := CASE WHEN to_regclass(format('%I.tr_trip_staff_rider', v_sch)) IS NULL THEN '''[]''::jsonb' ELSE format($s$
    COALESCE((SELECT jsonb_agg(jsonb_build_object('enrollment_id', y.enrollment_id, 'staf_id', y.staf_id,
                'emp_code', m.emp_code, 'name', COALESCE(m.stafname, 'Staff ' || y.staf_id), 'designation', m.designation,
                'stop_id', y.stop_id, 'status', y.status, 'boarded_at', y.boarded_at, 'alighted_at', y.alighted_at,
                'marked_client_at', to_jsonb(y)->'marked_client_at', 'is_extra', y.is_extra)
                ORDER BY sy.visit_seq NULLS LAST, m.stafname, y.enrollment_id)
              FROM %1$I.tr_trip_staff_rider y
              LEFT JOIN %2$s m ON m.staf_id = y.staf_id
              LEFT JOIN %1$I.tr_trip_stop sy ON sy.trip_id = y.trip_id AND sy.stop_id = y.stop_id
             WHERE y.trip_id = t.trip_id), '[]'::jsonb)$s$, v_sch, v_mast) END;
  EXECUTE format($q$
    SELECT COALESCE(jsonb_agg(q.x ORDER BY q.st, q.id), '[]'::jsonb) FROM (
      SELECT t.planned_start_at AS st, t.trip_id AS id, jsonb_build_object(
        'trip_id', t.trip_id, 'trip_date', t.trip_date, 'direction', t.direction, 'status', t.status,
        'planned_start_at', t.planned_start_at, 'planned_end_at', t.planned_end_at,
        'actual_start_at', t.actual_start_at, 'actual_end_at', t.actual_end_at,
        'start_odometer_km', t.start_odometer_km, 'end_odometer_km', t.end_odometer_km,
        'cancel_reason', t.cancel_reason, 'updated_at', t.updated_at,
        -- transport_35: the driver's trip
        'status_reason_code', t.status_reason_code, 'running_km', t.running_km,
        'start_odometer_photo_url', t.start_odometer_photo_url, 'end_odometer_photo_url', t.end_odometer_photo_url,
        'started_by_staff_id', t.started_by_staff_id, 'ended_by_staff_id', t.ended_by_staff_id,
        'vehicle_odometer_km', v.odometer_km,
        'my_check_in_at', (SELECT min(m.check_in_at) FROM %1$I.tr_trip_staff m WHERE m.trip_id = t.trip_id AND m.staff_id = $1),
        'checklist', COALESCE((SELECT jsonb_agg(jsonb_build_object('item_id', a.item_id, 'result', a.result, 'remarks', a.remarks,
                         'checked_at', a.checked_at) ORDER BY a.item_id)
                       FROM %1$I.tr_trip_checklist a WHERE a.trip_id = t.trip_id), '[]'::jsonb),
        'schedule_code', s.schedule_code, 'schedule_name', s.schedule_name,
        'route_id', t.route_id, 'route_code', r.route_code, 'route_name', r.route_name,
        'vehicle_id', t.vehicle_id, 'vehicle_code', v.vehicle_code, 'registration_no', v.registration_no,
        'capacity', v.seating_capacity + COALESCE(v.additional_capacity, 0), 'has_gps', v.has_gps,
        -- how the bus is followed (transport_39): NONE = the crew tap "Arrived"
        'tracking_mode', COALESCE(to_jsonb(v)->>'tracking_mode', 'NONE'),
        'my_roles', (SELECT jsonb_agg(DISTINCT m.duty_role) FROM %1$I.tr_trip_staff m
                      WHERE m.trip_id = t.trip_id AND m.staff_id = $1),
        'crew', COALESCE((SELECT jsonb_agg(jsonb_build_object('staff_id', f.staff_id, 'full_name', f.full_name,
                    'duty_role', ts.duty_role, 'is_substitute', ts.is_substitute, 'mobile', f.mobile)
                    ORDER BY CASE ts.duty_role WHEN 'DRIVER' THEN 1 WHEN 'CONDUCTOR' THEN 2 WHEN 'ATTENDER' THEN 3 ELSE 4 END, f.full_name)
                  FROM %1$I.tr_trip_staff ts JOIN public.tr_staff f ON f.staff_id = ts.staff_id
                 WHERE ts.trip_id = t.trip_id), '[]'::jsonb),
        'students_expected', (SELECT count(*) FROM %1$I.tr_trip_student x WHERE x.trip_id = t.trip_id AND x.status = 'EXPECTED'),
        'students_total', (SELECT count(*) FROM %1$I.tr_trip_student x WHERE x.trip_id = t.trip_id),
        'boarded', (SELECT count(*) FROM %1$I.tr_trip_student x WHERE x.trip_id = t.trip_id AND x.status = 'BOARDED'),
        'staff_expected', %2$s,
        'replaces_trip_id', t.replaces_trip_id,
        'replaces_vehicle_code', (SELECT ov.vehicle_code FROM %1$I.tr_trip o JOIN public.tr_vehicle ov ON ov.vehicle_id = o.vehicle_id
                                   WHERE o.trip_id = t.replaces_trip_id),
        -- an alternate vehicle runs it (transport_37): the usual one
        'original_vehicle_code', (SELECT uv.vehicle_code FROM public.tr_vehicle uv
                                   WHERE uv.vehicle_id = (to_jsonb(t)->>'original_vehicle_id')::bigint),
        'stops', COALESCE((SELECT jsonb_agg(jsonb_build_object('stop_id', ss.stop_id, 'visit_seq', ss.visit_seq,
                    'stop_name', sp.stop_name, 'landmark', sp.landmark, 'latitude', sp.latitude, 'longitude', sp.longitude,
                    'planned_at', ss.planned_at, 'actual_arrival_at', ss.actual_arrival_at, 'status', ss.status,
                    'expected_students', ss.expected_students, 'arrival_source', to_jsonb(ss)->'arrival_source') ORDER BY ss.visit_seq)
                  FROM %1$I.tr_trip_stop ss JOIN public.tr_stop sp ON sp.stop_id = ss.stop_id
                 WHERE ss.trip_id = t.trip_id), '[]'::jsonb),
        -- the riders (transport_36's columns through to_jsonb, so this file runs before 36 adds them)
        'students', COALESCE((SELECT jsonb_agg(jsonb_build_object('trip_student_id', to_jsonb(x)->'trip_student_id',
                    'rider_uuid', to_jsonb(x)->'client_uuid', 'enrollment_id', x.enrollment_id, 'student_id', x.student_id,
                    'adm_no', su.stuadmno, 'name', COALESCE(su.stuname, 'Student ' || x.student_id), 'class', su.stuclass,
                    'stop_id', x.stop_id, 'status', x.status, 'rider_type', COALESCE(to_jsonb(x)->'rider_type', '"ENROLLED"'),
                    'extra_reason', to_jsonb(x)->'extra_reason', 'boarded_at', x.boarded_at, 'alighted_at', x.alighted_at,
                    'handed_over_to', to_jsonb(x)->'handed_over_to', 'handover_relation', to_jsonb(x)->'handover_relation',
                    'marked_client_at', to_jsonb(x)->'marked_client_at',
                    'told_before', x.mark_method IS NULL AND x.status IN ('ABSENT', 'PARENT_PICKUP'))
                    ORDER BY sx.visit_seq NULLS LAST, su.stuname, x.student_id)
                  FROM %1$I.tr_trip_student x
                  LEFT JOIN %3$s su ON su.stu_id = x.student_id
                  LEFT JOIN %1$I.tr_trip_stop sx ON sx.trip_id = x.trip_id AND sx.stop_id = x.stop_id
                 WHERE x.trip_id = t.trip_id), '[]'::jsonb),
        'staff_riders', %4$s) AS x
        FROM %1$I.tr_trip t
        JOIN %1$I.tr_trip_schedule s ON s.schedule_id = t.schedule_id
        JOIN public.tr_route r ON r.route_id = t.route_id
        JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id
       WHERE t.inst_id = $2 AND t.trip_date = $3
         AND EXISTS (SELECT 1 FROM %1$I.tr_trip_staff me WHERE me.trip_id = t.trip_id AND me.staff_id = $1)) q $q$,
    v_sch,
    CASE WHEN to_regclass(format('%I.tr_trip_staff_rider', v_sch)) IS NOT NULL
         THEN format('(SELECT count(*) FROM %I.tr_trip_staff_rider y WHERE y.trip_id = t.trip_id AND y.status = ''EXPECTED'')', v_sch)
         ELSE '0' END,
    v_stu, v_staff)
    INTO v_out USING c.staff_id, c.ins, v_date;
  RETURN jsonb_build_object('trip_date', v_date, 'today', transport_core._today(), 'server_time', now(), 'trips', v_out);
END $$;

-- The status and code lists of the transport tables (their CHECK
-- constraints), so tool/gen_enums.dart can keep the app's enums equal:
-- {"tr_trip.status": ["SCHEDULED", ...], ...}. Not secret; no token needed.
CREATE OR REPLACE FUNCTION transport_core.crew_enums()
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT COALESCE(jsonb_object_agg(k, vals), '{}'::jsonb) FROM (
    SELECT DISTINCT ON (c.relname, a.attname) c.relname || '.' || a.attname AS k,
           (SELECT jsonb_agg(m[1] ORDER BY o) FROM regexp_matches(pg_get_constraintdef(k.oid), '''([A-Z_0-9]+)''', 'g')
                   WITH ORDINALITY AS mm(m, o)) AS vals
      FROM pg_constraint k
      JOIN pg_class c ON c.oid = k.conrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = k.conkey[1]
     WHERE k.contype = 'c' AND cardinality(k.conkey) = 1 AND c.relname LIKE 'tr\_%'
       AND (n.nspname = 'public' OR n.nspname = (SELECT max(nspname) FROM pg_namespace WHERE nspname ~ '^transport[0-9]{8}$'))
       AND pg_get_constraintdef(k.oid) ~ 'ANY \(+ARRAY\['   -- varchar lists read "ANY ((ARRAY[", char ones "ANY (ARRAY["
     ORDER BY c.relname, a.attname, n.nspname) q
   WHERE vals IS NOT NULL
$$;

-- ---------------------------------------------------------------------
-- 5. Desktop: the crew app login of a transport staff member
-- ---------------------------------------------------------------------
-- {staff_id, mobile, has_password, must_change, locked_until, last_login_at,
--  same_mobile: [names of other active staff with this mobile],
--  devices: [{app_device_id, platform, model, os_version, app_version,
--  is_active, last_seen_at, created_at, revoked_at, sessions}]}
CREATE OR REPLACE FUNCTION transport_core.staff_app_access(p_token text, p_staff_id bigint)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; f public.tr_staff;
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Transport Staff']);
  SELECT * INTO f FROM public.tr_staff WHERE staff_id = p_staff_id AND inst_id = c.ins;
  IF NOT FOUND THEN RAISE EXCEPTION 'The staff member was not found. Refresh the list.'; END IF;
  RETURN (SELECT jsonb_build_object(
    'staff_id', f.staff_id, 'mobile', f.mobile, 'status', f.status,
    'has_password', COALESCE(l.password_hash IS NOT NULL, false), 'must_change', COALESCE(l.must_change, true),
    'locked_until', CASE WHEN l.locked_until > now() THEN l.locked_until END, 'last_login_at', l.last_login_at,
    'same_mobile', COALESCE((SELECT jsonb_agg(o.full_name ORDER BY o.full_name) FROM public.tr_staff o
                              WHERE o.staff_id <> f.staff_id AND o.status IN ('ACTIVE', 'ON_LEAVE')
                                AND transport_core._mobile10(o.mobile) = transport_core._mobile10(f.mobile)), '[]'::jsonb),
    'devices', COALESCE((SELECT jsonb_agg(jsonb_build_object('app_device_id', d.app_device_id, 'platform', d.platform,
                  'model', d.model, 'os_version', d.os_version, 'app_version', d.app_version, 'is_active', d.is_active,
                  'last_seen_at', d.last_seen_at, 'created_at', d.created_at, 'revoked_at', d.revoked_at,
                  'sessions', (SELECT count(*) FROM public.tr_crew_session s
                                WHERE s.app_device_id = d.app_device_id AND NOT s.revoked AND s.expires_at > now()))
                  ORDER BY d.is_active DESC, d.last_seen_at DESC NULLS LAST)
                FROM public.tr_app_device d WHERE d.staff_id = f.staff_id), '[]'::jsonb))
    FROM (SELECT 1) one LEFT JOIN public.tr_staff_login l ON l.staff_id = f.staff_id);
END $$;

-- {staff_id, password, must_change (default true: the crew member picks
-- their own after signing in), sign_out (true: end every session now)}.
CREATE OR REPLACE FUNCTION transport_core.staff_app_password_set(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; f public.tr_staff; v_pw text := p_row->>'password'; v_others text;
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Transport Staff']);
  SELECT * INTO f FROM public.tr_staff WHERE staff_id = (p_row->>'staff_id')::bigint AND inst_id = c.ins;
  IF NOT FOUND THEN RAISE EXCEPTION 'The staff member was not found. Refresh the list.'; END IF;
  IF f.status NOT IN ('ACTIVE', 'ON_LEAVE') THEN
    RAISE EXCEPTION '% is %: only active staff can use the crew app.', f.full_name, lower(f.status);
  END IF;
  IF length(transport_core._mobile10(f.mobile)) <> 10 THEN
    RAISE EXCEPTION 'Give % a 10-digit mobile number first: it is their crew app login.', f.full_name;
  END IF;
  SELECT string_agg(o.full_name, ', ' ORDER BY o.full_name) INTO v_others FROM public.tr_staff o
   WHERE o.staff_id <> f.staff_id AND o.status IN ('ACTIVE', 'ON_LEAVE')
     AND transport_core._mobile10(o.mobile) = transport_core._mobile10(f.mobile);
  IF v_others IS NOT NULL THEN
    RAISE EXCEPTION '% has the same mobile number as %. Each person needs their own number to sign in to the crew app.',
      f.full_name, v_others;
  END IF;
  IF v_pw IS NULL OR length(v_pw) < 6 OR length(v_pw) > 64 THEN
    RAISE EXCEPTION 'The app password needs 6 to 64 letters or digits.';
  END IF;
  INSERT INTO public.tr_staff_login AS x (staff_id, inst_id, password_hash, must_change, created_by, updated_by)
  VALUES (f.staff_id, f.inst_id, crypt(v_pw, gen_salt('bf', 8)), COALESCE((p_row->>'must_change')::boolean, true), c.usr, c.usr)
  ON CONFLICT (staff_id) DO UPDATE
     SET password_hash = EXCLUDED.password_hash, must_change = EXCLUDED.must_change,
         wrong_tries = 0, locked_until = NULL, updated_by = c.usr;
  IF COALESCE((p_row->>'sign_out')::boolean, false) THEN
    UPDATE public.tr_crew_session SET revoked = true, revoked_at = now(), revoked_reason = 'password reset by the office'
     WHERE staff_id = f.staff_id AND NOT revoked;
  END IF;
  RETURN transport_core.staff_app_access(p_token, f.staff_id);
END $$;

-- {app_device_id, is_active}: remove a phone (its sessions end at once) or
-- allow it again.
CREATE OR REPLACE FUNCTION transport_core.staff_app_device_set(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; d public.tr_app_device; v_on boolean := COALESCE((p_row->>'is_active')::boolean, false);
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Transport Staff']);
  SELECT * INTO d FROM public.tr_app_device WHERE app_device_id = (p_row->>'app_device_id')::bigint AND inst_id = c.ins FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'The phone was not found. Refresh the list.'; END IF;
  UPDATE public.tr_app_device
     SET is_active = v_on, revoked_at = CASE WHEN v_on THEN NULL ELSE now() END,
         revoked_by = CASE WHEN v_on THEN NULL ELSE c.usr END
   WHERE app_device_id = d.app_device_id;
  IF NOT v_on THEN
    UPDATE public.tr_crew_session SET revoked = true, revoked_at = now(), revoked_reason = 'phone removed by the office'
     WHERE app_device_id = d.app_device_id AND NOT revoked;
  END IF;
  RETURN transport_core.staff_app_access(p_token, d.staff_id);
END $$;

-- ---------------------------------------------------------------------
-- 6. Public wrappers and grants
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tr_crew_login(p_mobile text, p_password text, p_device jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_login(p_mobile, p_password, p_device) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_login_otp(p_mobile text, p_otp text, p_device jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_login_otp(p_mobile, p_otp, p_device) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_set_password(p_token text, p_old text, p_new text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_set_password(p_token, p_old, p_new) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_refresh(p_token text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_refresh(p_token) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_logout(p_token text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_logout(p_token) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_me(p_token text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_me(p_token) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_trips(p_token text, p_date date)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_trips(p_token, p_date) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_enums()
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_enums() $$;

CREATE OR REPLACE FUNCTION public.tr_staff_app_access(p_token text, p_staff_id bigint)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.staff_app_access(p_token, p_staff_id) $$;

CREATE OR REPLACE FUNCTION public.tr_staff_app_password_set(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.staff_app_password_set(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_staff_app_device_set(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.staff_app_device_set(p_token, p_row) $$;

REVOKE ALL ON FUNCTION public.tr_crew_login(text, text, jsonb), public.tr_crew_login_otp(text, text, jsonb),
                       public.tr_crew_set_password(text, text, text), public.tr_crew_refresh(text),
                       public.tr_crew_logout(text), public.tr_crew_me(text), public.tr_crew_trips(text, date),
                       public.tr_crew_enums(), public.tr_staff_app_access(text, bigint),
                       public.tr_staff_app_password_set(text, jsonb), public.tr_staff_app_device_set(text, jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_crew_login(text, text, jsonb), public.tr_crew_login_otp(text, text, jsonb),
                          public.tr_crew_set_password(text, text, text), public.tr_crew_refresh(text),
                          public.tr_crew_logout(text), public.tr_crew_me(text), public.tr_crew_trips(text, date),
                          public.tr_crew_enums(), public.tr_staff_app_access(text, bigint),
                          public.tr_staff_app_password_set(text, jsonb), public.tr_staff_app_device_set(text, jsonb)
  TO anon, authenticated;

REVOKE ALL ON FUNCTION public.crew_otp_issue(text), public.crew_otp_cancel(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.crew_otp_issue(text), public.crew_otp_cancel(text) TO service_role;

-- ---------------------------------------------------------------------
-- 7. The request gate (public.app_pre_request): a call without a staff or
--    parent session reaches only the functions named in app_gate.rpc_open.
--    The crew app has no such session -- each tr_crew_* function checks the
--    crew token itself -- so they are added there (appended; the list is
--    otherwise left as it is). Nothing to do where there is no app_gate.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION transport_core._gate_open(p_rpcs text[])
RETURNS void LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  IF to_regclass('public.app_gate') IS NULL THEN RETURN; END IF;
  UPDATE public.app_gate
     SET rpc_open = COALESCE(rpc_open, '{}'::text[])
                    || ARRAY(SELECT x FROM unnest(p_rpcs) WITH ORDINALITY u(x, o)
                              WHERE NOT x = ANY (COALESCE(rpc_open, '{}'::text[])) ORDER BY o),
         updated_at = now()
   WHERE id = 1 AND NOT (p_rpcs <@ COALESCE(rpc_open, '{}'::text[]));
END $$;

SELECT transport_core._gate_open(ARRAY['tr_crew_login', 'tr_crew_login_otp', 'tr_crew_set_password', 'tr_crew_refresh',
                                       'tr_crew_logout', 'tr_crew_me', 'tr_crew_trips', 'tr_crew_enums']);

-- As at the end of file 02: transport_core is reached only through the
-- public wrappers (this file runs after 02, so its functions need it again).
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

COMMIT;
