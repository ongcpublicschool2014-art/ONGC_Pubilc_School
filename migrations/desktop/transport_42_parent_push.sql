-- =====================================================================
--  SCHOOL TRANSPORT - parents get a phone notification about the bus
--  (2026-12-11)
--
--  Every bus alert is a message in the parent app's Notifications list
--  (the school app's notification table, notitype 'transport') and a row
--  of tr_notification_log (channel PUSH, recipient 'parent app'). This
--  file adds two alerts and sends every one of them to the parent's phone
--  as a push notification (Firebase), even when the app is closed.
--
--    TRIP_STARTED   the child's bus started its pickup or drop trip, with
--                   the time it should reach the child's stop.
--                   Transport Setup: tr_settings.notify_trip_started.
--    ETA_ALERT      the bus will reach the child's stop in about
--                   tr_settings.eta_alert_minutes. Transport Setup:
--                   tr_settings.notify_bus_near. The time is the
--                   timetable's: the trip's planned time from the last
--                   stop reached (or from its start) to the child's stop,
--                   added to when that stop was reached (or the trip
--                   started). Worked out at the start, at every stop
--                   reached (GPS or the crew's "Arrived") and once a
--                   minute (pg_cron job transport-eta-alerts).
--    BOARDED, DROPPED, REACHED_SCHOOL, NOT_BOARDED  from the crew's marks,
--                   as before (transport_39, tr_settings.manual_mode_
--                   notifications).
--
--  The phone:
--    public.push_device   the parent app on a phone: its Firebase token,
--                         the parent's mobile and school. The app signs it
--                         up after the parent signs in (push_register,
--                         with the parent's session) and takes it off at
--                         sign-out (push_unregister). Alerts find it by the
--                         mobile only, so a parent with children in two
--                         schools of a trust gets both schools' alerts (the
--                         app's session is for one school, the mobile is
--                         the same).
--    public.push_queue    one row per alert to send to the child's
--                         parents' phones, queued by trg_notification_log_
--                         push from tr_notification_log (only when
--                         tr_settings.push_enabled and a parent of the
--                         child has the app on a phone; kept a week, job
--                         push-queue-week). Kept closed: only the
--                         Edge Function parent-push reads it, with the
--                         service role: push_claim gives it the alerts
--                         due with the phones of each child's parents
--                         (parents.payinchargemob = the mobile signed in),
--                         push_done records what was sent. An alert older
--                         than an hour is not sent any more (SKIPPED).
--
--  Every year schema gets the triggers (as transport_39 does):
--    tr_trip               trg_trip_started_notify  (the start)
--    tr_trip_stop          trg_trip_stop_eta        (a stop reached)
--    tr_notification_log   trg_notification_log_push
--
--  Safe to run again.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Transport Setup: the two new alerts (off until the school turns
--    them on, like the marks' alert)
-- ---------------------------------------------------------------------
ALTER TABLE public.tr_settings
  ADD COLUMN IF NOT EXISTS notify_trip_started boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS notify_bus_near     boolean NOT NULL DEFAULT false;

-- ---------------------------------------------------------------------
-- 2. The phones and the queue
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.push_device (
  device_id    bigserial PRIMARY KEY,
  ins_id       integer     NOT NULL,
  mobile       varchar(15) NOT NULL,
  fcm_token    text        NOT NULL UNIQUE,
  platform     varchar(10) NOT NULL DEFAULT 'android',
  app          varchar(10) NOT NULL DEFAULT 'parent',
  is_active    boolean     NOT NULL DEFAULT true,
  created_at   timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now()
);
DROP INDEX IF EXISTS public.ix_push_device_parent;  -- was (ins_id, mobile)
CREATE INDEX IF NOT EXISTS ix_push_device_mobile ON public.push_device (mobile) WHERE is_active;

CREATE TABLE IF NOT EXISTS public.push_queue (
  push_id     bigserial PRIMARY KEY,
  ins_id      integer     NOT NULL,
  stu_id      integer     NOT NULL,
  app_schema  text        NOT NULL,   -- the school app's year: the child's parents
  event_code  varchar(20),
  trip_id     bigint,
  title       text        NOT NULL,
  body        text        NOT NULL,
  status      varchar(10) NOT NULL DEFAULT 'QUEUED',
  attempts    smallint    NOT NULL DEFAULT 0,
  sent_count  smallint    NOT NULL DEFAULT 0,
  error_text  text,
  created_at  timestamptz NOT NULL DEFAULT now(),
  claimed_at  timestamptz,
  sent_at     timestamptz,
  CONSTRAINT ck_push_queue_status CHECK (status IN ('QUEUED', 'SENDING', 'SENT', 'FAILED', 'SKIPPED'))
);
CREATE INDEX IF NOT EXISTS ix_push_queue_due ON public.push_queue (push_id) WHERE status IN ('QUEUED', 'SENDING');

-- closed: only the functions below (SECURITY DEFINER) touch them
ALTER TABLE public.push_device ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_queue  ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.push_device, public.push_queue FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.push_device_device_id_seq, public.push_queue_push_id_seq FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3. The parent app: sign the phone up / off
-- ---------------------------------------------------------------------
-- p_token = the parent's session (create_parent_session). -> true.
CREATE OR REPLACE FUNCTION public.push_register(p_token text, p_fcm text, p_platform text DEFAULT 'android')
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE s record; v_fcm text := btrim(COALESCE(p_fcm, ''));
BEGIN
  SELECT a.par_id, a.par_mob, a.ins_id INTO s
    FROM public.app_session a
   WHERE a.token_hash = encode(digest(COALESCE(p_token, ''), 'sha256'), 'hex')
     AND a.par_id IS NOT NULL AND NOT COALESCE(a.revoked, false)
     AND (a.expires_at IS NULL OR a.expires_at > now());
  IF s.par_id IS NULL OR s.ins_id IS NULL OR NULLIF(btrim(s.par_mob), '') IS NULL THEN
    RAISE EXCEPTION 'NOT_SIGNED_IN: Sign in again.' USING ERRCODE = 'P0001';
  END IF;
  IF length(v_fcm) NOT BETWEEN 20 AND 4096 THEN
    RAISE EXCEPTION 'BAD_REQUEST: This is not a phone token.' USING ERRCODE = 'P0001';
  END IF;
  INSERT INTO public.push_device (ins_id, mobile, fcm_token, platform)
  VALUES (s.ins_id, btrim(s.par_mob), v_fcm, left(COALESCE(NULLIF(btrim(p_platform), ''), 'android'), 10))
  ON CONFLICT (fcm_token) DO UPDATE
     SET ins_id = EXCLUDED.ins_id, mobile = EXCLUDED.mobile, platform = EXCLUDED.platform,
         is_active = true, last_seen_at = now();
  RETURN true;
END $$;

-- The phone's token is its own key: whoever holds it may take it off.
CREATE OR REPLACE FUNCTION public.push_unregister(p_fcm text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public' AS $$
  UPDATE public.push_device SET is_active = false, last_seen_at = now()
   WHERE fcm_token = btrim(COALESCE(p_fcm, '')) AND is_active
  RETURNING true
$$;

REVOKE ALL ON FUNCTION public.push_register(text, text, text), public.push_unregister(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.push_register(text, text, text), public.push_unregister(text) TO anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. The Edge Function parent-push (service role only)
-- ---------------------------------------------------------------------
-- -> [{push_id, title, body, tokens: [..], data: {type, event, stu_id}}]
-- The alerts due, marked SENDING (taken again after 2 minutes if no
-- answer came; at most 3 tries). An alert with no phone to go to is
-- SKIPPED here.
CREATE OR REPLACE FUNCTION public.push_claim(p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE q record; v_tokens text[]; v_out jsonb := '[]'::jsonb;
BEGIN
  UPDATE public.push_queue SET status = 'SKIPPED', error_text = 'Too old to send'
   WHERE status IN ('QUEUED', 'SENDING') AND created_at < now() - interval '60 minutes';
  UPDATE public.push_queue SET status = 'FAILED', error_text = COALESCE(error_text, 'No answer from the sender')
   WHERE status = 'SENDING' AND attempts >= 3 AND claimed_at < now() - interval '2 minutes';

  FOR q IN
    UPDATE public.push_queue p
       SET status = 'SENDING', attempts = p.attempts + 1, claimed_at = now()
     WHERE p.push_id IN (SELECT x.push_id FROM public.push_queue x
                          WHERE (x.status = 'QUEUED' OR (x.status = 'SENDING' AND x.claimed_at < now() - interval '2 minutes'))
                            AND x.attempts < 3
                          ORDER BY x.push_id
                          LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200)
                          FOR UPDATE SKIP LOCKED)
    RETURNING p.*
  LOOP
    v_tokens := NULL;
    BEGIN
      EXECUTE format('SELECT array_agg(DISTINCT d.fcm_token) FROM public.push_device d
                       WHERE d.is_active
                         AND d.mobile IN (SELECT p.payinchargemob FROM %1$I.parents p
                                            JOIN %1$I.parentdetail pd ON pd.par_id = p.par_id
                                           WHERE pd.stu_id = $1 AND pd.activestatus = 1 AND p.activestatus = 1)',
                     q.app_schema)
         INTO v_tokens USING q.stu_id;
    EXCEPTION WHEN OTHERS THEN
      UPDATE public.push_queue SET status = 'FAILED', error_text = left(SQLERRM, 500) WHERE push_id = q.push_id;
      CONTINUE;
    END;
    IF v_tokens IS NULL THEN
      UPDATE public.push_queue SET status = 'SKIPPED', error_text = 'The parent app is not signed in on any phone'
       WHERE push_id = q.push_id;
      CONTINUE;
    END IF;
    v_out := v_out || jsonb_build_object(
      'push_id', q.push_id, 'title', q.title, 'body', q.body, 'tokens', to_jsonb(v_tokens),
      'data', jsonb_build_object('type', 'transport', 'event', COALESCE(q.event_code, ''), 'stu_id', q.stu_id::text));
  END LOOP;
  RETURN v_out;
END $$;

-- p_results: [{push_id, sent (phones reached), error, retry (true: try
-- again later), bad_tokens: [tokens Firebase no longer knows]}] -> rows.
CREATE OR REPLACE FUNCTION public.push_done(p_results jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE x jsonb; v_sent integer; v_n integer := 0;
BEGIN
  FOR x IN SELECT e FROM jsonb_array_elements(COALESCE(p_results, '[]'::jsonb)) e LOOP
    v_sent := COALESCE((x->>'sent')::integer, 0);
    UPDATE public.push_queue
       SET status = CASE WHEN v_sent > 0 THEN 'SENT'
                         WHEN COALESCE((x->>'retry')::boolean, false) AND attempts < 3 THEN 'QUEUED'
                         ELSE 'FAILED' END,
           sent_count = v_sent,
           sent_at = CASE WHEN v_sent > 0 THEN now() END,
           error_text = left(NULLIF(x->>'error', ''), 500)
     WHERE push_id = (x->>'push_id')::bigint AND status = 'SENDING';
    IF FOUND THEN v_n := v_n + 1; END IF;
    UPDATE public.push_device SET is_active = false
     WHERE fcm_token IN (SELECT jsonb_array_elements_text(COALESCE(x->'bad_tokens', '[]'::jsonb)));
  END LOOP;
  RETURN v_n;
END $$;

REVOKE ALL ON FUNCTION public.push_claim(integer), public.push_done(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.push_claim(integer), public.push_done(jsonb) TO service_role;

-- ---------------------------------------------------------------------
-- 5. An alert in the parent app's list (+ the log row, which queues the
--    phone alert below). As transport_39 writes the marks' alerts.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION transport_core._parent_alert(p_sch text, p_app text, p_ins bigint, p_trip bigint, p_stop bigint,
                                                        p_stu bigint, p_event text, p_tpl bigint, p_text text)
RETURNS void LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  EXECUTE format('INSERT INTO %I.notification (ins_id, stu_id, notititle, notibody, notitype) VALUES ($1, $2, $3, $4, $5)', p_app)
    USING p_ins::integer, p_stu::integer, 'School bus', p_text, 'transport';
  EXECUTE format('INSERT INTO %I.tr_notification_log (inst_id, event_code, channel, trip_id, stop_id, student_id, recipient,
                                                       template_id, message_text, status, sent_at)
                  VALUES ($1, $2, ''PUSH'', $3, $4, $5, ''parent app'', $6, $7, ''SENT'', now())', p_sch)
    USING p_ins, p_event, p_trip, p_stop, p_stu, p_tpl, p_text;
END $$;

-- The active template of an alert (English first), else NULL.
CREATE OR REPLACE FUNCTION transport_core._push_template(p_ins bigint, p_event text, OUT template_id bigint, OUT body text)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT tpl.template_id, tpl.body FROM public.tr_notification_template tpl
   WHERE tpl.inst_id = p_ins AND tpl.event_code = p_event AND tpl.channel = 'PUSH' AND tpl.is_active
   ORDER BY tpl.language_code = 'en' DESC, tpl.language_code LIMIT 1
$$;

-- ---------------------------------------------------------------------
-- 6. The bus started: each child on the trip (once a day each way)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION transport_core.trip_started_alerts(p_sch text, p_trip bigint)
RETURNS integer LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE t record; r record; v_app text; v_tpl record; v_text text; v_n integer := 0;
BEGIN
  PERFORM transport_core._check_year_schema(p_sch);
  EXECUTE format('SELECT t.trip_id, t.inst_id, t.trip_date, t.direction, t.status, t.actual_start_at, t.planned_start_at,
                         v.vehicle_code, v.registration_no, rt.route_name
                    FROM %I.tr_trip t JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id
                    LEFT JOIN public.tr_route rt ON rt.route_id = t.route_id
                   WHERE t.trip_id = $1', p_sch) INTO t USING p_trip;
  IF t.trip_id IS NULL OR t.status <> 'IN_PROGRESS' OR t.trip_date <> transport_core._today() THEN RETURN 0; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tr_settings s WHERE s.inst_id = t.inst_id AND s.notify_trip_started) THEN RETURN 0; END IF;
  v_app := transport_core._crew_app_year(t.inst_id, p_sch);
  IF v_app IS NULL OR to_regclass(format('%I.notification', v_app)) IS NULL THEN RETURN 0; END IF;
  SELECT * INTO v_tpl FROM transport_core._push_template(t.inst_id, 'TRIP_STARTED');

  FOR r IN EXECUTE format($q$
      SELECT ts.student_id, ts.stop_id, sp.stop_name, s.stuname,
             COALESCE(t.actual_start_at, now()) + (st.planned_at - t.planned_start_at) AS eta
        FROM %1$I.tr_trip_student ts
        JOIN %1$I.tr_trip t ON t.trip_id = ts.trip_id
        LEFT JOIN %1$I.tr_trip_stop st ON st.trip_id = ts.trip_id AND st.stop_id = ts.stop_id
        LEFT JOIN public.tr_stop sp ON sp.stop_id = ts.stop_id
        LEFT JOIN %2$I.students s ON s.stu_id = ts.student_id
       WHERE ts.trip_id = $1 AND ts.rider_type = 'ENROLLED' AND ts.status IN ('EXPECTED', 'BOARDED')
         AND NOT EXISTS (SELECT 1 FROM %1$I.tr_notification_log l JOIN %1$I.tr_trip o ON o.trip_id = l.trip_id
                          WHERE l.student_id = ts.student_id AND l.event_code = 'TRIP_STARTED' AND l.channel = 'PUSH'
                            AND o.trip_date = t.trip_date AND o.direction = t.direction)$q$, p_sch, v_app)
     USING p_trip
  LOOP
    v_text := COALESCE(v_tpl.body, CASE WHEN t.direction = 'PICKUP'
                THEN '{student_name}''s school bus {vehicle_code} started the pickup trip at {time}.'
                ELSE '{student_name}''s school bus {vehicle_code} left school on the drop trip at {time}.' END
              || CASE WHEN r.eta IS NOT NULL AND r.stop_name IS NOT NULL
                      THEN ' It should reach {stop_name} at about {eta_time}.' ELSE '' END);
    -- the fields transport_core._template_fields offers for TRIP_STARTED (file 02), and the child's
    v_text := replace(replace(replace(replace(replace(replace(replace(v_text,
                '{student_name}', COALESCE(r.stuname, 'Your child')),
                '{vehicle_code}', COALESCE(t.vehicle_code, '')),
                '{vehicle_no}',   COALESCE(t.registration_no, '')),
                '{route_name}',   COALESCE(t.route_name, '')),
                '{stop_name}',    COALESCE(r.stop_name, '')),
                '{time}',         to_char(COALESCE(t.actual_start_at, now()) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM')),
                '{eta_time}',     COALESCE(to_char(r.eta AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'), ''));
    PERFORM transport_core._parent_alert(p_sch, v_app, t.inst_id, t.trip_id, r.stop_id, r.student_id, 'TRIP_STARTED',
                                         v_tpl.template_id, v_text);
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END $$;

-- ---------------------------------------------------------------------
-- 7. The bus is near: the stops it should reach within eta_alert_minutes
--    (once a trip each stop; once a day each way each child)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION transport_core.trip_eta_alerts(p_sch text, p_trip bigint)
RETURNS integer LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE t record; a record; d record; r record; v_lead integer; v_app text; v_tpl record; v_text text; v_n integer := 0;
  v_from timestamptz; v_plan timestamptz; v_seq integer;
BEGIN
  PERFORM transport_core._check_year_schema(p_sch);
  EXECUTE format('SELECT t.trip_id, t.inst_id, t.trip_date, t.direction, t.status, t.actual_start_at, t.planned_start_at,
                         v.vehicle_code, v.registration_no
                    FROM %I.tr_trip t JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id
                   WHERE t.trip_id = $1', p_sch) INTO t USING p_trip;
  IF t.trip_id IS NULL OR t.status <> 'IN_PROGRESS' OR t.actual_start_at IS NULL OR t.trip_date <> transport_core._today() THEN
    RETURN 0;
  END IF;
  SELECT s.eta_alert_minutes INTO v_lead FROM public.tr_settings s WHERE s.inst_id = t.inst_id AND s.notify_bus_near;
  IF v_lead IS NULL OR v_lead <= 0 THEN RETURN 0; END IF;

  -- from where: the last stop reached, else the start
  EXECUTE format('SELECT ts.visit_seq, ts.actual_arrival_at, ts.planned_at FROM %I.tr_trip_stop ts
                   WHERE ts.trip_id = $1 AND ts.actual_arrival_at IS NOT NULL AND ts.planned_at IS NOT NULL
                   ORDER BY ts.visit_seq DESC LIMIT 1', p_sch) INTO a USING p_trip;
  v_from := COALESCE(a.actual_arrival_at, t.actual_start_at);
  v_plan := COALESCE(a.planned_at, t.planned_start_at);
  v_seq  := COALESCE(a.visit_seq, -1);
  IF v_plan IS NULL THEN RETURN 0; END IF;

  -- the stops ahead: when the bus should be there
  EXECUTE format('UPDATE %I.tr_trip_stop ts SET eta_at = $2 + (ts.planned_at - $3), eta_updated_at = now()
                   WHERE ts.trip_id = $1 AND ts.visit_seq > $4 AND ts.actual_arrival_at IS NULL AND ts.planned_at IS NOT NULL
                     AND ts.eta_at IS DISTINCT FROM $2 + (ts.planned_at - $3)', p_sch)
    USING p_trip, v_from, v_plan, v_seq;

  v_app := transport_core._crew_app_year(t.inst_id, p_sch);
  IF v_app IS NULL OR to_regclass(format('%I.notification', v_app)) IS NULL THEN RETURN 0; END IF;
  SELECT * INTO v_tpl FROM transport_core._push_template(t.inst_id, 'ETA_ALERT');

  FOR d IN EXECUTE format('UPDATE %I.tr_trip_stop ts SET eta_alert_sent_at = now()
                            WHERE ts.trip_id = $1 AND ts.visit_seq > $2 AND ts.actual_arrival_at IS NULL
                              AND ts.eta_alert_sent_at IS NULL AND ts.status IN (''PENDING'', ''APPROACHING'')
                              AND ts.eta_at IS NOT NULL AND ts.eta_at <= now() + make_interval(mins => $3)
                          RETURNING ts.stop_id, ts.eta_at', p_sch)
     USING p_trip, v_seq, v_lead
  LOOP
    -- under 2 minutes away (the first stop at the start, a stop just after
    -- the last one): too late to be of use, so only marked done
    CONTINUE WHEN d.eta_at <= now() + interval '2 minutes';
    FOR r IN EXECUTE format($q$
        SELECT ts.student_id, sp.stop_name, s.stuname
          FROM %1$I.tr_trip_student ts
          LEFT JOIN public.tr_stop sp ON sp.stop_id = ts.stop_id
          LEFT JOIN %2$I.students s ON s.stu_id = ts.student_id
         WHERE ts.trip_id = $1 AND ts.stop_id = $2 AND ts.rider_type = 'ENROLLED'
           AND ts.status = ANY ($3)
           AND NOT EXISTS (SELECT 1 FROM %1$I.tr_notification_log l JOIN %1$I.tr_trip o ON o.trip_id = l.trip_id
                            WHERE l.student_id = ts.student_id AND l.event_code = 'ETA_ALERT' AND l.channel = 'PUSH'
                              AND o.trip_date = $4 AND o.direction = $5)$q$, p_sch, v_app)
       USING p_trip, d.stop_id,
             CASE WHEN t.direction = 'PICKUP' THEN ARRAY['EXPECTED'] ELSE ARRAY['EXPECTED', 'BOARDED'] END,
             t.trip_date, t.direction
    LOOP
      v_text := COALESCE(v_tpl.body, CASE WHEN t.direction = 'PICKUP'
                  THEN 'School bus {vehicle_code} will reach {stop_name} in about {eta_min} minutes to pick up {student_name}.'
                  ELSE 'School bus {vehicle_code} will reach {stop_name} in about {eta_min} minutes with {student_name}.' END);
      -- the fields transport_core._template_fields offers for ETA_ALERT (file 02), and the child's
      v_text := replace(replace(replace(replace(replace(v_text,
                  '{student_name}', COALESCE(r.stuname, 'your child')),
                  '{vehicle_code}', COALESCE(t.vehicle_code, '')),
                  '{vehicle_no}',   COALESCE(t.registration_no, '')),
                  '{stop_name}',    COALESCE(r.stop_name, '')),
                  '{eta_min}',      GREATEST(1, ceil(EXTRACT(EPOCH FROM (d.eta_at - now())) / 60))::integer::text);
      PERFORM transport_core._parent_alert(p_sch, v_app, t.inst_id, t.trip_id, d.stop_id, r.student_id, 'ETA_ALERT',
                                           v_tpl.template_id, v_text);
      v_n := v_n + 1;
    END LOOP;
  END LOOP;
  RETURN v_n;
END $$;

-- Every running trip of today, every year (the pg_cron job, once a minute).
CREATE OR REPLACE FUNCTION transport_core.eta_alerts_tick()
RETURNS integer LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE s text; v_trip bigint; v_n integer := 0;
BEGIN
  FOR s IN SELECT nspname FROM pg_namespace WHERE nspname ~ '^transport\d{8}$' ORDER BY nspname LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip', s)) IS NULL;
    FOR v_trip IN EXECUTE format('SELECT trip_id FROM %I.tr_trip WHERE status = ''IN_PROGRESS'' AND trip_date = $1', s)
        USING transport_core._today()
    LOOP
      BEGIN
        v_n := v_n + transport_core.trip_eta_alerts(s, v_trip);
      EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'Bus-near alerts of trip % (%) not made: %', v_trip, s, SQLERRM;
      END;
    END LOOP;
  END LOOP;
  RETURN v_n;
END $$;

-- ---------------------------------------------------------------------
-- 8. The triggers. A failure here never stops the start, the stop or
--    the mark.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION transport_core.fn_trip_started_notify()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM 'IN_PROGRESS' OR OLD.status IS NOT DISTINCT FROM 'IN_PROGRESS' THEN RETURN NULL; END IF;
  BEGIN
    PERFORM transport_core.trip_started_alerts(TG_TABLE_SCHEMA, NEW.trip_id);
    PERFORM transport_core.trip_eta_alerts(TG_TABLE_SCHEMA, NEW.trip_id);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Parent alerts for the start of trip % not made: %', NEW.trip_id, SQLERRM;
  END;
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION transport_core.fn_trip_stop_eta()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  IF NEW.actual_arrival_at IS NULL OR NEW.actual_arrival_at IS NOT DISTINCT FROM OLD.actual_arrival_at THEN RETURN NULL; END IF;
  BEGIN
    PERFORM transport_core.trip_eta_alerts(TG_TABLE_SCHEMA, NEW.trip_id);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Bus-near alerts of trip % not made: %', NEW.trip_id, SQLERRM;
  END;
  RETURN NULL;
END $$;

-- An alert for the parent app (transport_39's marks and the two above):
-- queued for the phones too, when one of the child's parents has the app
-- signed in on a phone.
CREATE OR REPLACE FUNCTION transport_core.fn_notification_log_push()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v_app text; v_phone boolean;
BEGIN
  IF NEW.channel IS DISTINCT FROM 'PUSH' OR NEW.recipient IS DISTINCT FROM 'parent app'
     OR NEW.status IS DISTINCT FROM 'SENT' OR NEW.student_id IS NULL OR NEW.message_text IS NULL THEN
    RETURN NULL;
  END IF;
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.tr_settings s WHERE s.inst_id = NEW.inst_id AND s.push_enabled) THEN RETURN NULL; END IF;
    v_app := transport_core._crew_app_year(NEW.inst_id, TG_TABLE_SCHEMA);
    IF v_app IS NULL THEN RETURN NULL; END IF;
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.push_device d
                     WHERE d.is_active
                       AND d.mobile IN (SELECT p.payinchargemob FROM %1$I.parents p
                                          JOIN %1$I.parentdetail pd ON pd.par_id = p.par_id
                                         WHERE pd.stu_id = $1 AND pd.activestatus = 1 AND p.activestatus = 1))', v_app)
       INTO v_phone USING NEW.student_id::integer;
    IF NOT v_phone THEN RETURN NULL; END IF;
    INSERT INTO public.push_queue (ins_id, stu_id, app_schema, event_code, trip_id, title, body)
    VALUES (NEW.inst_id::integer, NEW.student_id::integer, v_app, NEW.event_code, NEW.trip_id, 'School bus', NEW.message_text);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Phone alert for student % not queued: %', NEW.student_id, SQLERRM;
  END;
  RETURN NULL;
END $$;

DO $$
DECLARE s name;
BEGIN
  FOR s IN SELECT nspname FROM pg_namespace WHERE nspname ~ '^transport\d{8}$' ORDER BY nspname LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip', s)) IS NULL;
    EXECUTE format('CREATE OR REPLACE TRIGGER trg_trip_started_notify AFTER UPDATE OF status ON %I.tr_trip
                    FOR EACH ROW EXECUTE FUNCTION transport_core.fn_trip_started_notify()', s);
    EXECUTE format('CREATE OR REPLACE TRIGGER trg_trip_stop_eta AFTER UPDATE OF actual_arrival_at ON %I.tr_trip_stop
                    FOR EACH ROW EXECUTE FUNCTION transport_core.fn_trip_stop_eta()', s);
    EXECUTE format('CREATE OR REPLACE TRIGGER trg_notification_log_push AFTER INSERT ON %I.tr_notification_log
                    FOR EACH ROW EXECUTE FUNCTION transport_core.fn_notification_log_push()', s);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 9. Once a minute: the bus-near alerts of the running trips (pg_cron, as
--    transport_26's nightly trips). The job history and the phone alerts
--    are kept a week (each night, 00:50 IST).
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.schedule('transport-eta-alerts', '* * * * *', 'SELECT transport_core.eta_alerts_tick()');
    PERFORM cron.schedule('cron-history-week', '20 19 * * *',
                          $c$DELETE FROM cron.job_run_details WHERE end_time < now() - interval '7 days'$c$);
    PERFORM cron.schedule('push-queue-week', '25 19 * * *',
                          $c$DELETE FROM public.push_queue WHERE created_at < now() - interval '7 days'$c$);
  ELSE
    RAISE NOTICE 'pg_cron is not installed: bus-near alerts are made only when a trip starts or a stop is reached';
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_cron not available (%): bus-near alerts are made only when a trip starts or a stop is reached', SQLERRM;
END $$;

-- As at the end of files 02, 33, 35, 36, 37 and 39.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
