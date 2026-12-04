-- =====================================================================
--  SCHOOL TRANSPORT - trip times in India time
--
--  The database runs in UTC. Trips were made with `date + schedule time`
--  (transport_core.fn_generate_trips, file 05), which reads a schedule's
--  07:00 as 07:00 UTC -- 12:30 in India -- so Daily Trips and the crew app
--  showed every trip 5 hours 30 minutes late. File 05 now makes them with
--  transport_core._school_ts (the school's clock, Asia/Kolkata).
--
--  transport_core.fix_trip_times_ist() moves the trips made the old way:
--    a trip whose start, read as UTC, is its schedule's start time (and, in
--    India, is not) gets its start and end read as India time instead;
--    a trip stop whose time, read as UTC, is its schedule stop's time, the same.
--  Only trips that match their schedule this way are moved, so a trip that is
--  right is never touched and running it again moves nothing. It returns
--  {"<year schema>": {"trips": n, "stops": n}} for the years it changed.
--  The parent app's bus screen shows the schedule's own times and real GPS
--  times, so it needed no change.
--
--  Safe to run again.
-- =====================================================================

BEGIN;

CREATE OR REPLACE FUNCTION transport_core.fix_trip_times_ist()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE s text; n_trips integer; n_stops integer; v_out jsonb := '{}'::jsonb;
BEGIN
  FOR s IN SELECT n.nspname FROM pg_namespace n WHERE n.nspname ~ '^transport[0-9]{8}$' ORDER BY 1 LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip', s)) IS NULL;
    EXECUTE format($q$
      UPDATE %1$I.tr_trip t
         SET planned_start_at = (t.planned_start_at AT TIME ZONE 'UTC') AT TIME ZONE 'Asia/Kolkata',
             planned_end_at   = (t.planned_end_at   AT TIME ZONE 'UTC') AT TIME ZONE 'Asia/Kolkata'
        FROM %1$I.tr_trip_schedule sc
       WHERE sc.schedule_id = t.schedule_id
         AND (t.planned_start_at AT TIME ZONE 'UTC')::time = sc.planned_start
         AND (t.planned_start_at AT TIME ZONE 'Asia/Kolkata')::time <> sc.planned_start $q$, s);
    GET DIAGNOSTICS n_trips = ROW_COUNT;
    EXECUTE format($q$
      UPDATE %1$I.tr_trip_stop ts
         SET planned_at = (ts.planned_at AT TIME ZONE 'UTC') AT TIME ZONE 'Asia/Kolkata'
        FROM %1$I.tr_trip t, %1$I.tr_trip_schedule_stop ss
       WHERE t.trip_id = ts.trip_id AND ss.schedule_id = t.schedule_id AND ss.stop_id = ts.stop_id
         AND (ts.planned_at AT TIME ZONE 'UTC')::time = ss.planned_time
         AND (ts.planned_at AT TIME ZONE 'Asia/Kolkata')::time <> ss.planned_time $q$, s);
    GET DIAGNOSTICS n_stops = ROW_COUNT;
    IF n_trips + n_stops > 0 THEN
      v_out := v_out || jsonb_build_object(s, jsonb_build_object('trips', n_trips, 'stops', n_stops));
    END IF;
  END LOOP;
  RETURN v_out;
END $$;

SELECT transport_core.fix_trip_times_ist();

-- As at the end of file 02: transport_core is reached only through the
-- public wrappers.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

COMMIT;
