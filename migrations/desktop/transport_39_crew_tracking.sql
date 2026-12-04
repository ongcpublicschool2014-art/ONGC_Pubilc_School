-- =====================================================================
--  SCHOOL TRANSPORT - the crew app (FIT Transport Crew), part 5: how each
--  bus is followed, the driver's phone as its GPS, stops reached by GPS,
--  and parents told from the crew's marks  (docs/DRIVER_APP_DESIGN.md,
--  phase 5)
--
--    public.tr_vehicle    tracking_mode: HARDWARE_GPS (a tracker is fitted),
--                         MOBILE_GPS (the driver's phone sends the bus's
--                         position while a trip runs) or NONE (the crew tap
--                         "Arrived" at each stop). When the column is made,
--                         a vehicle with a tracker on it (GPS Mapping) is
--                         HARDWARE_GPS, the others NONE (002, A1).
--    public.tr_settings   manual_mode_notifications (002's name): the
--                         parents are told in their app when the crew or
--                         the office marks their child on today's trips.
--  Every year schema:
--    tr_trip_student      trg_trip_student_notify: a mark (BOARDED;
--                         ALIGHTED at the stop on a drop, at school on a
--                         pickup; ABSENT or NO_SHOW on a pickup) puts the
--                         alert in the school app's notification table, the
--                         one the parent app shows, once per child, alert
--                         and day's pickup or drop; tr_notification_log
--                         keeps what was sent.
--
--  tr_crew_gps_pings(token, row)  a batch of the phone's positions on one
--      trip of a MOBILE_GPS bus. The phone is made a GPS device
--      (tr_gps_device MOBILE_APP, tr_app_device.gps_device_id) on its first
--      position. Each position is kept in tr_gps_ping once, moves the bus on
--      the map (tr_vehicle_live) and the trip (last_*, km, top speed), and
--      marks the stops the bus reaches and leaves.
--  transport_core._gps_stops       a stop is reached within its radius
--      (tr_stop.geofence_radius_m, else Transport Setup's), and left beyond
--      it. The trackers' positions (gps_ingest, transport_05) use it too.
--
--  Errors are 'CODE: message', as in transport_33 to 37.
--
--  Safe to run again.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. How a bus is followed; parents told from the marks
-- ---------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_schema = 'public' AND table_name = 'tr_vehicle' AND column_name = 'tracking_mode') THEN
    ALTER TABLE public.tr_vehicle ADD COLUMN tracking_mode varchar(12) NOT NULL DEFAULT 'NONE';
    -- once, when the column is made: a vehicle with a tracker on it
    UPDATE public.tr_vehicle v SET tracking_mode = 'HARDWARE_GPS'
     WHERE v.has_gps
       AND (v.gps_device_id IS NOT NULL
            OR EXISTS (SELECT 1 FROM public.tr_vehicle_gps_device g WHERE g.vehicle_id = v.vehicle_id AND g.removed_on IS NULL));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_vehicle_tracking_mode' AND conrelid = 'public.tr_vehicle'::regclass) THEN
    ALTER TABLE public.tr_vehicle ADD CONSTRAINT ck_vehicle_tracking_mode
      CHECK (tracking_mode IN ('HARDWARE_GPS', 'MOBILE_GPS', 'NONE'));
  END IF;
END $$;

ALTER TABLE public.tr_settings
  ADD COLUMN IF NOT EXISTS manual_mode_notifications boolean NOT NULL DEFAULT false;

-- ---------------------------------------------------------------------
-- 2. Distance, and the stops a position reaches or leaves
-- ---------------------------------------------------------------------
-- Metres between two places (haversine; no PostGIS needed).
CREATE OR REPLACE FUNCTION transport_core._metres(a_lat numeric, a_lon numeric, b_lat numeric, b_lon numeric)
RETURNS double precision LANGUAGE sql IMMUTABLE AS $$
  SELECT 2 * 6371000 * asin(LEAST(1, sqrt(
           power(sin(radians((b_lat - a_lat)::float8) / 2), 2)
           + cos(radians(a_lat::float8)) * cos(radians(b_lat::float8)) * power(sin(radians((b_lon - a_lon)::float8) / 2), 2))))
$$;

-- One position of a trip's bus: the stops not reached yet within their
-- radius are ARRIVED (arrival_source GPS, a STOP_ARRIVED event); a stop
-- reached before and now out of its radius is DEPARTED. Only between the
-- trip's start and end. Returns how many stops were reached.
CREATE OR REPLACE FUNCTION transport_core._gps_stops(p_sch text, p_trip bigint, p_lat numeric, p_lon numeric, p_at timestamptz)
RETURNS integer LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v_n integer := 0; r record;
BEGIN
  FOR r IN EXECUTE format($q$
      UPDATE %1$I.tr_trip_stop ts
         SET actual_arrival_at = $4, status = 'ARRIVED', arrival_source = 'GPS'   -- delay_minutes follows
        FROM public.tr_stop sp, %1$I.tr_trip t LEFT JOIN public.tr_settings st ON st.inst_id = t.inst_id
       WHERE ts.trip_id = $1 AND t.trip_id = ts.trip_id AND sp.stop_id = ts.stop_id
         AND ts.actual_arrival_at IS NULL AND ts.status IN ('PENDING', 'APPROACHING')
         AND t.actual_start_at IS NOT NULL AND $4 >= t.actual_start_at AND (t.actual_end_at IS NULL OR $4 <= t.actual_end_at)
         AND transport_core._metres(sp.latitude, sp.longitude, $2, $3) <= COALESCE(sp.geofence_radius_m, st.default_geofence_m, 100)
      RETURNING ts.stop_id, t.inst_id, sp.stop_name $q$, p_sch)
    USING p_trip, p_lat, p_lon, p_at LOOP
    v_n := v_n + 1;
    EXECUTE format('INSERT INTO %I.tr_trip_event (inst_id, trip_id, event_type, severity, event_at, stop_id, latitude, longitude, details)
                    VALUES ($1, $2, ''STOP_ARRIVED'', ''INFO'', $3, $4, $5, $6, $7)', p_sch)
      USING r.inst_id, p_trip, p_at, r.stop_id, p_lat, p_lon, jsonb_build_object('source', 'GPS', 'stop_name', r.stop_name);
  END LOOP;
  EXECUTE format($q$
      UPDATE %1$I.tr_trip_stop ts SET actual_departure_at = $4, status = 'DEPARTED'
        FROM public.tr_stop sp, %1$I.tr_trip t LEFT JOIN public.tr_settings st ON st.inst_id = t.inst_id
       WHERE ts.trip_id = $1 AND t.trip_id = ts.trip_id AND sp.stop_id = ts.stop_id
         AND ts.status = 'ARRIVED' AND ts.actual_departure_at IS NULL AND $4 > ts.actual_arrival_at
         AND (t.actual_end_at IS NULL OR $4 <= t.actual_end_at)
         AND transport_core._metres(sp.latitude, sp.longitude, $2, $3) > COALESCE(sp.geofence_radius_m, st.default_geofence_m, 100) $q$, p_sch)
    USING p_trip, p_lat, p_lon, p_at;
  RETURN v_n;
END $$;

-- ---------------------------------------------------------------------
-- 3. The phone's positions
-- ---------------------------------------------------------------------
-- {trip_id, trip_date, pings: [{at, lat, lon, speed_kmph, heading,
-- accuracy_m, altitude_m, battery_pct}] (100 at most, oldest first)} ->
-- {accepted, duplicates, refused: [{i, reason}], stops_arrived}.
-- The batch is refused as a whole (NOT_PHONE_TRACKED, TRIP_CANCELLED,
-- BAD_REQUEST) or one position at a time (refused, with why). A position
-- sent again (the same phone and time) is a duplicate, not a second one.
-- Positions less accurate than 100 m are kept but neither reach a stop nor
-- add to the trip's km.
CREATE OR REPLACE FUNCTION transport_core.crew_gps_pings(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_mode text; v_dev bigint; p jsonb; i bigint; v_bad text; v_found boolean;
  v_lat numeric; v_lon numeric; v_at timestamptz; v_speed numeric; v_head int; v_acc numeric; v_alt numeric; v_batt int;
  v_ok int := 0; v_dup int := 0; v_ref jsonb := '[]'::jsonb; v_stops int := 0; v_km float8 := 0; v_max numeric; v_d float8;
  pv record; v_model text;
  -- the newest position of the batch
  n_lat numeric; n_lon numeric; n_at timestamptz; n_speed numeric; n_head int;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  SELECT v.tracking_mode INTO v_mode FROM public.tr_vehicle v WHERE v.vehicle_id = t.vehicle_id;
  IF v_mode IS DISTINCT FROM 'MOBILE_GPS' THEN
    RAISE EXCEPTION 'NOT_PHONE_TRACKED: Bus % is not followed by the phone.', t.vehicle_code USING ERRCODE = 'P0001';
  END IF;
  IF t.status = 'CANCELLED' THEN
    RAISE EXCEPTION 'TRIP_CANCELLED: Trip % is cancelled.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  IF jsonb_typeof(p_row->'pings') IS DISTINCT FROM 'array' OR jsonb_array_length(p_row->'pings') > 100 THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;

  -- this phone as a tracker, made on its first position
  SELECT d.gps_device_id, d.model INTO v_dev, v_model FROM public.tr_app_device d WHERE d.app_device_id = c.app_device_id FOR UPDATE;
  IF v_dev IS NULL THEN
    INSERT INTO public.tr_gps_device AS g (inst_id, device_type, imei, protocol, vendor_name, is_active)
    VALUES (c.ins, 'MOBILE_APP', 'APP' || c.app_device_id, 'APP', left(COALESCE(v_model, 'Crew phone'), 100), true)
    ON CONFLICT (imei) DO UPDATE SET is_active = true
    RETURNING g.device_id INTO v_dev;
    UPDATE public.tr_app_device SET gps_device_id = v_dev WHERE app_device_id = c.app_device_id;
  END IF;

  -- where the trip was last, for its km
  EXECUTE format('SELECT last_latitude AS lat, last_longitude AS lon, last_ping_at AS at FROM %I.tr_trip WHERE trip_id = $1', t.sch)
     INTO pv USING t.trip_id;

  FOR p, i IN SELECT e.value, e.ordinality - 1 FROM jsonb_array_elements(p_row->'pings') WITH ORDINALITY e LOOP
    v_bad := NULL;
    BEGIN
      v_lat := (p->>'lat')::numeric; v_lon := (p->>'lon')::numeric; v_at := (p->>'at')::timestamptz;
      v_speed := NULLIF(p->>'speed_kmph', '')::numeric;
      v_head := round(NULLIF(p->>'heading', '')::numeric)::int;
      v_acc := NULLIF(p->>'accuracy_m', '')::numeric;
      v_alt := NULLIF(p->>'altitude_m', '')::numeric;
      v_batt := round(NULLIF(p->>'battery_pct', '')::numeric)::int;
    EXCEPTION WHEN OTHERS THEN v_bad := 'unreadable value';
    END;
    IF v_bad IS NULL THEN
      v_bad := CASE
        WHEN v_lat IS NULL OR v_lon IS NULL OR v_lat NOT BETWEEN -90 AND 90 OR v_lon NOT BETWEEN -180 AND 180
             OR (v_lat = 0 AND v_lon = 0) THEN 'no usable position'
        WHEN v_at IS NULL THEN 'no time'
        WHEN v_at > now() + interval '10 minutes' THEN 'phone clock is ahead'
        WHEN v_at < now() - interval '7 days' THEN 'older than 7 days'
        WHEN (v_at AT TIME ZONE 'Asia/Kolkata')::date <> t.trip_date THEN 'not on the trip''s day' END;
    END IF;
    IF v_bad IS NOT NULL THEN
      v_ref := v_ref || jsonb_build_object('i', i, 'reason', v_bad);
      CONTINUE;
    END IF;
    v_lat := round(v_lat, 6); v_lon := round(v_lon, 6);
    v_head := CASE WHEN v_head IS NULL THEN NULL ELSE ((v_head % 360) + 360) % 360 END;
    v_batt := CASE WHEN v_batt BETWEEN 0 AND 100 THEN v_batt END;
    v_speed := CASE WHEN v_speed BETWEEN 0 AND 250 THEN round(v_speed, 1) END;
    v_acc := CASE WHEN v_acc >= 0 THEN LEAST(round(v_acc, 1), 99999) END;
    v_alt := CASE WHEN v_alt BETWEEN -999 AND 99999 THEN round(v_alt, 1) END;

    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I.tr_gps_ping g WHERE g.vehicle_id = $1 AND g.recorded_at = $2 AND g.device_id = $3)', t.sch)
       INTO v_found USING t.vehicle_id, v_at, v_dev;
    IF v_found THEN v_dup := v_dup + 1; CONTINUE; END IF;
    EXECUTE format('INSERT INTO %I.tr_gps_ping (inst_id, device_id, vehicle_id, trip_id, recorded_at, latitude, longitude, speed_kmph,
                      heading_deg, accuracy_m, altitude_m, battery_pct)
                    VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)', t.sch)
      USING c.ins, v_dev, t.vehicle_id, t.trip_id, v_at, v_lat, v_lon, v_speed, v_head::smallint, v_acc, v_alt, v_batt::smallint;
    v_ok := v_ok + 1;
    v_max := GREATEST(v_max, v_speed);
    IF n_at IS NULL OR v_at > n_at THEN
      n_lat := v_lat; n_lon := v_lon; n_at := v_at; n_speed := v_speed; n_head := v_head;
    END IF;
    IF v_acc IS NULL OR v_acc <= 100 THEN
      -- the km since the last good position (a jump faster than 150 km/h is a bad fix, not a drive)
      IF pv.at IS NOT NULL AND v_at > pv.at THEN
        v_d := transport_core._metres(pv.lat, pv.lon, v_lat, v_lon);
        IF v_d / GREATEST(EXTRACT(EPOCH FROM (v_at - pv.at)), 1) * 3.6 <= 150 THEN v_km := v_km + v_d / 1000; END IF;
      END IF;
      IF pv.at IS NULL OR v_at > pv.at THEN
        SELECT v_lat AS lat, v_lon AS lon, v_at AS at INTO pv;
      END IF;
      v_stops := v_stops + transport_core._gps_stops(t.sch, t.trip_id, v_lat, v_lon, v_at);
    END IF;
  END LOOP;

  IF v_ok > 0 THEN
    EXECUTE format('INSERT INTO %1$I.tr_vehicle_live AS l (vehicle_id, inst_id, trip_id, latitude, longitude, speed_kmph, heading_deg, recorded_at, updated_at)
                    VALUES ($1, $2, $3, $4, $5, $6, $7, $8, now())
                    ON CONFLICT (vehicle_id) DO UPDATE SET trip_id = EXCLUDED.trip_id, latitude = EXCLUDED.latitude,
                      longitude = EXCLUDED.longitude, speed_kmph = EXCLUDED.speed_kmph, heading_deg = EXCLUDED.heading_deg,
                      ignition_on = NULL, recorded_at = EXCLUDED.recorded_at, updated_at = now()
                    WHERE l.recorded_at < EXCLUDED.recorded_at', t.sch)
      USING t.vehicle_id, c.ins, t.trip_id, n_lat, n_lon, n_speed, n_head::smallint, n_at;
    EXECUTE format('UPDATE %I.tr_trip SET
                      last_latitude = CASE WHEN last_ping_at IS NULL OR last_ping_at < $4 THEN $2 ELSE last_latitude END,
                      last_longitude = CASE WHEN last_ping_at IS NULL OR last_ping_at < $4 THEN $3 ELSE last_longitude END,
                      last_ping_at = GREATEST(last_ping_at, $4),
                      gps_distance_km = CASE WHEN $5 > 0 THEN round(COALESCE(gps_distance_km, 0) + $5, 2) ELSE gps_distance_km END,
                      max_speed_kmph = GREATEST(max_speed_kmph, $6)
                    WHERE trip_id = $1', t.sch)
      USING t.trip_id, n_lat, n_lon, n_at, round(v_km::numeric, 2), v_max;
  END IF;
  RETURN jsonb_build_object('accepted', v_ok, 'duplicates', v_dup, 'refused', v_ref, 'stops_arrived', v_stops);
END $$;

-- ---------------------------------------------------------------------
-- 4. Parents told from the marks
-- ---------------------------------------------------------------------
-- After a rider's status changes (or a rider the crew add comes on), when
-- the school has manual_mode_notifications on: a mark made on the bus or
-- by the office (mark_method set; a day exception the parents told the
-- school has none) on a trip of today that is not cancelled. The text is
-- the school's PUSH template of the alert (Notification Templates; English
-- first), else the built-in one. A failure here never stops the mark.
CREATE OR REPLACE FUNCTION transport_core.fn_trip_student_notify()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE t record; v_ev text; v_n integer; v_app text; v_name text; v_stop text; v_tpl record; v_text text; v_at timestamptz;
BEGIN
  IF NEW.mark_method IS NULL THEN RETURN NULL; END IF;
  IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN RETURN NULL; END IF;
  IF TG_OP = 'INSERT' AND NEW.rider_type = 'ENROLLED' THEN RETURN NULL; END IF;
  BEGIN
    EXECUTE format('SELECT t.trip_id, t.inst_id, t.trip_date, t.direction, t.status, v.vehicle_code, v.registration_no
                      FROM %I.tr_trip t JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id WHERE t.trip_id = $1', TG_TABLE_SCHEMA)
       INTO t USING NEW.trip_id;
    IF t.trip_id IS NULL OR t.status = 'CANCELLED' OR t.trip_date <> transport_core._today() THEN RETURN NULL; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.tr_settings s WHERE s.inst_id = t.inst_id AND s.manual_mode_notifications) THEN RETURN NULL; END IF;
    v_ev := CASE
      WHEN NEW.status = 'BOARDED' THEN 'BOARDED'
      WHEN NEW.status = 'ALIGHTED' AND t.direction = 'DROP' THEN 'DROPPED'
      WHEN NEW.status = 'ALIGHTED' THEN 'REACHED_SCHOOL'
      WHEN NEW.status IN ('ABSENT', 'NO_SHOW') AND t.direction = 'PICKUP' THEN 'NOT_BOARDED' END;
    IF v_ev IS NULL THEN RETURN NULL; END IF;
    -- once per child, alert and the day's pickup or drop (a mark undone and
    -- made again, a replacement trip)
    EXECUTE format('SELECT count(*) FROM %1$I.tr_notification_log l JOIN %1$I.tr_trip o ON o.trip_id = l.trip_id
                     WHERE l.student_id = $1 AND l.event_code = $2 AND l.channel = ''PUSH'' AND o.trip_date = $3 AND o.direction = $4',
                   TG_TABLE_SCHEMA)
       INTO v_n USING NEW.student_id, v_ev, t.trip_date, t.direction;
    IF v_n > 0 THEN RETURN NULL; END IF;
    v_app := transport_core._crew_app_year(t.inst_id, TG_TABLE_SCHEMA);
    IF v_app IS NULL OR to_regclass(format('%I.notification', v_app)) IS NULL THEN RETURN NULL; END IF;
    IF to_regclass(format('%I.students', v_app)) IS NOT NULL THEN
      EXECUTE format('SELECT s.stuname FROM %I.students s WHERE s.stu_id = $1', v_app) INTO v_name USING NEW.student_id;
    END IF;
    SELECT sp.stop_name INTO v_stop FROM public.tr_stop sp WHERE sp.stop_id = NEW.stop_id;
    v_at := COALESCE(CASE WHEN NEW.status = 'BOARDED' THEN NEW.boarded_at ELSE NEW.alighted_at END, now());
    SELECT tpl.template_id, tpl.body INTO v_tpl FROM public.tr_notification_template tpl
     WHERE tpl.inst_id = t.inst_id AND tpl.event_code = v_ev AND tpl.channel = 'PUSH' AND tpl.is_active
     ORDER BY tpl.language_code = 'en' DESC, tpl.language_code LIMIT 1;
    v_text := COALESCE(v_tpl.body, CASE v_ev
      WHEN 'BOARDED'        THEN '{student_name} boarded school bus {vehicle_code} at {stop_name} at {time}.'
      WHEN 'DROPPED'        THEN '{student_name} got off school bus {vehicle_code} at {stop_name} at {time}.'
      WHEN 'REACHED_SCHOOL' THEN '{student_name} reached school on bus {vehicle_code} at {time}.'
      ELSE                       '{student_name} did not board school bus {vehicle_code} at {stop_name} today ({trip_date}).' END);
    -- the fields transport_core._template_fields offers for these alerts (file 02)
    v_text := replace(replace(replace(replace(replace(replace(v_text,
                '{student_name}', COALESCE(v_name, 'Your child')),
                '{vehicle_code}', COALESCE(t.vehicle_code, '')),
                '{vehicle_no}',   COALESCE(t.registration_no, '')),
                '{stop_name}',    COALESCE(v_stop, '')),
                '{time}',         to_char(v_at AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM')),
                '{trip_date}',    to_char(t.trip_date, 'DD-MM-YYYY'));
    EXECUTE format('INSERT INTO %I.notification (ins_id, stu_id, notititle, notibody, notitype) VALUES ($1, $2, $3, $4, $5)', v_app)
      USING t.inst_id::integer, NEW.student_id::integer, 'School bus', v_text, 'transport';
    EXECUTE format('INSERT INTO %I.tr_notification_log (inst_id, event_code, channel, trip_id, stop_id, student_id, recipient,
                                                         template_id, message_text, status, sent_at)
                    VALUES ($1, $2, ''PUSH'', $3, $4, $5, ''parent app'', $6, $7, ''SENT'', now())', TG_TABLE_SCHEMA)
      USING t.inst_id, v_ev, t.trip_id, NEW.stop_id, NEW.student_id, v_tpl.template_id, v_text;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Parent alert for student % on trip % not sent: %', NEW.student_id, NEW.trip_id, SQLERRM;
  END;
  RETURN NULL;
END $$;

DO $$
DECLARE s name;
BEGIN
  FOR s IN SELECT nspname FROM pg_namespace WHERE nspname ~ '^transport\d{8}$' ORDER BY nspname LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip_student', s)) IS NULL;
    EXECUTE format('CREATE OR REPLACE TRIGGER trg_trip_student_notify AFTER INSERT OR UPDATE OF status ON %I.tr_trip_student
                    FOR EACH ROW EXECUTE FUNCTION transport_core.fn_trip_student_notify()', s);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 5. Public wrapper and the request gate
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tr_crew_gps_pings(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_gps_pings(p_token, p_row) $$;

REVOKE ALL ON FUNCTION public.tr_crew_gps_pings(text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_crew_gps_pings(text, jsonb) TO anon, authenticated;

-- The crew app has no staff or parent session; the function checks the
-- crew token itself (transport_33, section 7).
SELECT transport_core._gate_open(ARRAY['tr_crew_gps_pings']);

-- As at the end of files 02, 33, 35, 36 and 37.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

COMMIT;
