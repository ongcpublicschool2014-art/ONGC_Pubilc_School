-- =====================================================================
--  SCHOOL TRANSPORT - the crew app (FIT Transport Crew), part 3:
--  the attender's roster  (docs/DRIVER_APP_DESIGN.md, phase 3)
--
--  The children and staff on the bus, stop by stop: boarded, got off at
--  their stop (and who took the child), absent, no-show, returned to
--  school; "Arrived" at a stop when the bus has no GPS; a rider who is not
--  on the trip's list (from another bus, or not enrolled for transport)
--  added with a reason. The close check of transport_35 then names who is
--  still on board.
--
--    public.tr_settings   allow_other_vehicle_riders, allow_non_enrolled_riders
--                         (Transport Setup)
--  Every year schema:
--    tr_trip_student      a key of its own, trip_student_id, so a child with
--                         no enrollment can ride (enrollment_id empty); still
--                         one row per enrollment and per student on a trip;
--                         rider_type ENROLLED, OTHER_VEHICLE (enrolled, on
--                         another bus that day) or NON_ENROLLED, kept in step
--                         with is_extra (transport_29: the desktop's Add
--                         Student is OTHER_VEHICLE); extra_reason and
--                         extra_remarks; handed_over_to / handover_relation
--                         at the drop; status RETURNED_TO_SCHOOL;
--                         marked_client_at (the phone's time of the last
--                         mark: a mark sent late does not undo a newer one),
--                         marked_by_staff_id (a crew mark; marked_by stays the
--                         desktop's user), client_uuid (the app's add)
--    tr_trip_staff_rider  marked_client_at, marked_by_staff_id
--    tr_trip_stop         arrival_source GPS | MANUAL, marked_by_staff_id
--
--  Crew functions (public, any client; the crew token is the check; each
--  write takes a client_uuid and a repeat returns the first answer):
--    tr_crew_attendance_save(token, row)  marks of a trip, saved together
--    tr_crew_stop_arrive(token, row)      "Arrived" at a stop
--    tr_crew_extra_rider_add(token, row)  a rider who is not on the list
--    tr_crew_rider_search(token, row)     the students one can add (a read)
--  tr_crew_trips (transport_33) sends each trip's riders, so the roster
--  works with no signal.
--
--  Errors are 'CODE: message' (TRIP_CLOSED, NOT_ENROLLED, ...), as in
--  transport_33 and 35.
--
--  Safe to run again.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. The app rules (Transport Setup)
-- ---------------------------------------------------------------------
ALTER TABLE public.tr_settings
  ADD COLUMN IF NOT EXISTS allow_other_vehicle_riders boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS allow_non_enrolled_riders  boolean NOT NULL DEFAULT true;

-- ---------------------------------------------------------------------
-- 2. Every year schema: the riders and the stops
-- ---------------------------------------------------------------------
-- rider_type and is_extra say the same: a rider added to the trip is not
-- ENROLLED. The desktop's Add Student (transport_29) sets only is_extra: a
-- rider of the route from another vehicle, so OTHER_VEHICLE, and as its
-- tooltip says, one who missed their own bus.
CREATE OR REPLACE FUNCTION transport_core.fn_trip_student_rider()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  IF NEW.is_extra AND NEW.rider_type = 'ENROLLED' THEN
    NEW.rider_type := 'OTHER_VEHICLE';
  END IF;
  NEW.is_extra := NEW.rider_type <> 'ENROLLED';
  IF NEW.is_extra THEN
    NEW.extra_reason := COALESCE(NEW.extra_reason, 'MISSED_OWN_BUS');
  END IF;
  RETURN NEW;
END $$;

DO $$
DECLARE s text; v_tbl regclass; v_con text; v_pk text[]; v_len integer;
BEGIN
  FOR s IN SELECT nspname FROM pg_namespace WHERE nspname ~ '^transport\d{8}$' ORDER BY nspname LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip_student', s)) IS NULL;
    v_tbl := format('%I.tr_trip_student', s)::regclass;

    -- the students of a trip: a key of their own
    EXECUTE format('ALTER TABLE %I.tr_trip_student ADD COLUMN IF NOT EXISTS trip_student_id bigint GENERATED ALWAYS AS IDENTITY', s);
    SELECT array_agg(a.attname::text ORDER BY a.attname) INTO v_pk
      FROM pg_index i JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)
     WHERE i.indrelid = v_tbl AND i.indisprimary;
    IF v_pk IS DISTINCT FROM ARRAY['trip_student_id'] THEN
      SELECT k.conname INTO v_con FROM pg_constraint k WHERE k.conrelid = v_tbl AND k.contype = 'p';
      IF v_con IS NOT NULL THEN
        EXECUTE format('ALTER TABLE %I.tr_trip_student DROP CONSTRAINT %I', s, v_con);
      END IF;
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT tr_trip_student_pkey PRIMARY KEY (trip_student_id)', s);
    END IF;
    -- still once per enrollment (several empty ones: the riders with none) and once per student
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_trip_student_enrollment' AND conrelid = v_tbl) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT uq_trip_student_enrollment UNIQUE (trip_id, enrollment_id)', s);
    END IF;
    EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uq_trip_student_student ON %I.tr_trip_student (trip_id, student_id)', s);
    EXECUTE format('ALTER TABLE %I.tr_trip_student ALTER COLUMN enrollment_id DROP NOT NULL', s);

    EXECUTE format('ALTER TABLE %I.tr_trip_student
      ADD COLUMN IF NOT EXISTS rider_type         varchar(14)  NOT NULL DEFAULT ''ENROLLED'',
      ADD COLUMN IF NOT EXISTS extra_reason       varchar(20),
      ADD COLUMN IF NOT EXISTS extra_remarks      text,
      ADD COLUMN IF NOT EXISTS handed_over_to     varchar(100),
      ADD COLUMN IF NOT EXISTS handover_relation  varchar(12),
      ADD COLUMN IF NOT EXISTS marked_client_at   timestamptz,
      ADD COLUMN IF NOT EXISTS marked_by_staff_id bigint REFERENCES public.tr_staff(staff_id),
      ADD COLUMN IF NOT EXISTS client_uuid        uuid', s);
    -- riders added on the desktop before this file: from another vehicle of the route
    EXECUTE format('UPDATE %I.tr_trip_student SET rider_type = ''OTHER_VEHICLE'', extra_reason = COALESCE(extra_reason, ''MISSED_OWN_BUS'')
                     WHERE is_extra AND rider_type = ''ENROLLED''', s);

    -- RETURNED_TO_SCHOOL (18 letters): the status gets wider and its list longer
    SELECT c.character_maximum_length INTO v_len FROM information_schema.columns c
     WHERE c.table_schema = s AND c.table_name = 'tr_trip_student' AND c.column_name = 'status';
    IF v_len < 20 THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ALTER COLUMN status TYPE varchar(20)', s);
    END IF;
    FOR v_con IN SELECT k.conname FROM pg_constraint k
                   JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
                  WHERE k.conrelid = v_tbl AND k.contype = 'c' AND cardinality(k.conkey) = 1
                    AND a.attname = 'status' AND k.conname <> 'ck_trip_student_status' LOOP
      EXECUTE format('ALTER TABLE %I.tr_trip_student DROP CONSTRAINT %I', s, v_con);
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_student_status' AND conrelid = v_tbl) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT ck_trip_student_status CHECK (status IN
        (''EXPECTED'', ''BOARDED'', ''ALIGHTED'', ''ABSENT'', ''NO_SHOW'', ''PARENT_PICKUP'', ''RETURNED_TO_SCHOOL''))', s);
    END IF;

    -- the lists (one column each, so tr_crew_enums gives them to the app) and how they fit together
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_student_rider_type' AND conrelid = v_tbl) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT ck_trip_student_rider_type
        CHECK (rider_type IN (''ENROLLED'', ''OTHER_VEHICLE'', ''NON_ENROLLED''))', s);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_student_rider_enrollment' AND conrelid = v_tbl) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT ck_trip_student_rider_enrollment
        CHECK ((rider_type = ''NON_ENROLLED'') = (enrollment_id IS NULL))', s);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_student_extra_reason' AND conrelid = v_tbl) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT ck_trip_student_extra_reason CHECK (extra_reason IN
        (''OWN_BUS_BREAKDOWN'', ''MISSED_OWN_BUS'', ''PARENT_REQUEST'', ''SCHOOL_EVENT'', ''EMERGENCY'', ''OTHER''))', s);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_student_extra_needed' AND conrelid = v_tbl) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT ck_trip_student_extra_needed
        CHECK (rider_type = ''ENROLLED'' OR extra_reason IS NOT NULL)', s);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_student_handover_relation' AND conrelid = v_tbl) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT ck_trip_student_handover_relation CHECK (handover_relation IN
        (''FATHER'', ''MOTHER'', ''GUARDIAN'', ''GRANDPARENT'', ''SIBLING'', ''RELATIVE'', ''OTHER''))', s);
    END IF;
    EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uq_trip_student_client ON %I.tr_trip_student (client_uuid) WHERE client_uuid IS NOT NULL', s);
    EXECUTE format('CREATE OR REPLACE TRIGGER trg_trip_student_rider BEFORE INSERT OR UPDATE ON %I.tr_trip_student
                    FOR EACH ROW EXECUTE FUNCTION transport_core.fn_trip_student_rider()', s);

    -- the staff who ride (transport_24)
    IF to_regclass(format('%I.tr_trip_staff_rider', s)) IS NOT NULL THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_staff_rider
        ADD COLUMN IF NOT EXISTS marked_client_at   timestamptz,
        ADD COLUMN IF NOT EXISTS marked_by_staff_id bigint REFERENCES public.tr_staff(staff_id)', s);
    END IF;

    -- the stops: "Arrived" marked by the crew when the bus has no GPS
    EXECUTE format('ALTER TABLE %I.tr_trip_stop
      ADD COLUMN IF NOT EXISTS arrival_source     varchar(8),
      ADD COLUMN IF NOT EXISTS marked_by_staff_id bigint REFERENCES public.tr_staff(staff_id)', s);
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_stop_arrival_source' AND conrelid = format('%I.tr_trip_stop', s)::regclass) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_stop ADD CONSTRAINT ck_trip_stop_arrival_source CHECK (arrival_source IN (''GPS'', ''MANUAL''))', s);
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 3. Helpers
-- ---------------------------------------------------------------------
-- The riders of a trip can be marked from its day on, and not once it is
-- cancelled. Also before the start (a drop's children board at school) and
-- after the end: marks a phone with no signal sends late still count.
CREATE OR REPLACE FUNCTION transport_core._crew_riders_open(p_status text, p_date date, p_code text)
RETURNS void LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  IF p_status = 'CANCELLED' THEN
    RAISE EXCEPTION 'TRIP_CLOSED: Trip % is cancelled.', p_code USING ERRCODE = 'P0001';
  END IF;
  IF p_date > transport_core._today() THEN
    RAISE EXCEPTION 'NOT_TODAY: Trip % is on %.', p_code, to_char(p_date, 'DD-MM-YYYY') USING ERRCODE = 'P0001';
  END IF;
END $$;

-- The boarded and dropped students of each stop of a trip, counted again.
-- (The trip's own boarded_students is left to the Daily Trips boarding
-- entry: changing the trip row would make the office's next save of it say
-- "changed by someone else".)
CREATE OR REPLACE FUNCTION transport_core._trip_stop_counts(p_sch text, p_trip_id bigint)
RETURNS void LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  EXECUTE format($q$
    UPDATE %1$I.tr_trip_stop ts
       SET boarded_count = c.b, alighted_count = c.a
      FROM (SELECT s.stop_id,
                   (SELECT count(*) FROM %1$I.tr_trip_student x WHERE x.trip_id = s.trip_id AND x.stop_id = s.stop_id
                       AND x.status IN ('BOARDED', 'ALIGHTED', 'RETURNED_TO_SCHOOL'))::smallint AS b,
                   (SELECT count(*) FROM %1$I.tr_trip_student x WHERE x.trip_id = s.trip_id AND x.stop_id = s.stop_id
                       AND x.status = 'ALIGHTED')::smallint AS a
              FROM %1$I.tr_trip_stop s WHERE s.trip_id = $1) c
     WHERE ts.trip_id = $1 AND ts.stop_id = c.stop_id
       AND (ts.boarded_count IS DISTINCT FROM c.b OR ts.alighted_count IS DISTINCT FROM c.a) $q$, p_sch)
    USING p_trip_id;
END $$;

-- The school app's schema of a transport year (its students and staffmast).
CREATE OR REPLACE FUNCTION transport_core._crew_app_year(p_ins bigint, p_sch text)
RETURNS text LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT iy.iyrschema FROM public.institutionyear iy
   WHERE iy.ins_id = p_ins AND transport_core.year_schema(iy.yrlabel) = p_sch
   ORDER BY iy.yrlabel DESC LIMIT 1
$$;

-- A student's bus enrollment that travels a way on a day (the latest), or NULL.
CREATE OR REPLACE FUNCTION transport_core._crew_enrollment(p_sch text, p_ins bigint, p_student bigint, p_date date, p_direction text)
RETURNS bigint LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v bigint;
BEGIN
  EXECUTE format('SELECT e.enrollment_id FROM %I.tr_student_enrollment e
                   WHERE e.inst_id = $1 AND e.student_id = $2 AND e.status = ''ACTIVE''
                     AND $3 >= e.start_date AND (e.end_date IS NULL OR $3 <= e.end_date) AND e.service_type IN (''BOTH'', $4)
                   ORDER BY e.start_date DESC, e.enrollment_id DESC LIMIT 1', p_sch)
     INTO v USING p_ins, p_student, p_date, p_direction;
  RETURN v;
END $$;

-- ---------------------------------------------------------------------
-- 4. The attender's roster
-- ---------------------------------------------------------------------
-- Marks of a trip's riders, saved together: {client_uuid, trip_id,
-- trip_date, client_at, marks: [{kind STUDENT | STAFF, trip_student_id or
-- rider_uuid (a student added on a phone), enrollment_id (staff), status,
-- at (the phone's time of the mark), handed_over_to, handover_relation}]}.
-- A student: EXPECTED (not marked), BOARDED, ALIGHTED (got off: at their
-- stop on a drop, at school on a pickup), ABSENT, NO_SHOW, PARENT_PICKUP,
-- RETURNED_TO_SCHOOL (a drop: nobody at the stop, brought back). Staff: the
-- same but the last two. The handover is kept for ALIGHTED only. Any crew
-- member of the trip (_crew_riders_open). A mark older than the rider's last
-- one (marked_client_at) is skipped, so a mark sent late does not undo a
-- newer one; so is a rider no longer on the trip.
-- -> {trip_id, saved, skipped: [{key, reason NEWER_MARK | NOT_ON_TRIP}]}.
CREATE OR REPLACE FUNCTION transport_core.crew_attendance_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; x jsonb; v_kind text; v_st text; v_at timestamptz; v_prev timestamptz;
  v_id bigint; v_ruuid uuid; v_key text; v_name text; v_rel text; v_n integer := 0; v_skip jsonb := '[]';
  v_staff boolean;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'attendance');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  PERFORM transport_core._crew_riders_open(t.status, t.trip_date, t.schedule_code);
  IF jsonb_typeof(p_row->'marks') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  v_staff := to_regclass(format('%I.tr_trip_staff_rider', t.sch)) IS NOT NULL;

  FOR x IN SELECT m FROM jsonb_array_elements(p_row->'marks') m LOOP
    v_kind := upper(COALESCE(x->>'kind', 'STUDENT'));
    v_st := upper(btrim(COALESCE(x->>'status', '')));
    IF v_kind NOT IN ('STUDENT', 'STAFF')
       OR v_st NOT IN ('EXPECTED', 'BOARDED', 'ALIGHTED', 'ABSENT', 'NO_SHOW', 'PARENT_PICKUP', 'RETURNED_TO_SCHOOL')
       OR (v_kind = 'STAFF' AND v_st IN ('PARENT_PICKUP', 'RETURNED_TO_SCHOOL'))
       OR (v_st = 'RETURNED_TO_SCHOOL' AND t.direction <> 'DROP') THEN
      RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
    END IF;
    v_at := transport_core._crew_client_at(jsonb_build_object('client_at', x->'at'));
    v_id := NULL; v_ruuid := NULL; v_prev := NULL;
    BEGIN
      v_id := NULLIF(x->>CASE v_kind WHEN 'STAFF' THEN 'enrollment_id' ELSE 'trip_student_id' END, '')::bigint;
      v_ruuid := NULLIF(x->>'rider_uuid', '')::uuid;
    EXCEPTION WHEN OTHERS THEN v_id := NULL; v_ruuid := NULL;
    END;
    v_key := COALESCE(v_id::text, v_ruuid::text, '?');

    IF v_kind = 'STUDENT' THEN
      EXECUTE format('SELECT x.trip_student_id, x.marked_client_at FROM %I.tr_trip_student x
                       WHERE x.trip_id = $1 AND (x.trip_student_id = $2 OR x.client_uuid = $3)
                       ORDER BY x.trip_student_id = $2 DESC NULLS LAST LIMIT 1 FOR UPDATE', t.sch)
         INTO v_id, v_prev USING t.trip_id, v_id, v_ruuid;
    ELSIF v_staff THEN
      EXECUTE format('SELECT y.enrollment_id, y.marked_client_at FROM %I.tr_trip_staff_rider y
                       WHERE y.trip_id = $1 AND y.enrollment_id = $2 FOR UPDATE', t.sch)
         INTO v_id, v_prev USING t.trip_id, v_id;
    ELSE
      v_id := NULL;
    END IF;
    IF v_id IS NULL THEN
      v_skip := v_skip || jsonb_build_object('key', v_key, 'reason', 'NOT_ON_TRIP');
      CONTINUE;
    END IF;
    IF v_prev IS NOT NULL AND v_prev > v_at THEN
      v_skip := v_skip || jsonb_build_object('key', v_key, 'reason', 'NEWER_MARK');
      CONTINUE;
    END IF;

    IF v_kind = 'STUDENT' THEN
      v_name := left(NULLIF(btrim(COALESCE(x->>'handed_over_to', '')), ''), 100);
      v_rel := upper(NULLIF(btrim(COALESCE(x->>'handover_relation', '')), ''));
      IF v_rel NOT IN ('FATHER', 'MOTHER', 'GUARDIAN', 'GRANDPARENT', 'SIBLING', 'RELATIVE', 'OTHER') THEN v_rel := 'OTHER'; END IF;
      EXECUTE format($q$
        UPDATE %I.tr_trip_student SET status = $2,
               boarded_at = CASE WHEN $2 = 'BOARDED' THEN CASE WHEN status = 'BOARDED' THEN COALESCE(boarded_at, $3) ELSE $3 END
                                 WHEN $2 IN ('ALIGHTED', 'RETURNED_TO_SCHOOL') THEN COALESCE(boarded_at, $3) END,
               alighted_at = CASE WHEN $2 IN ('ALIGHTED', 'RETURNED_TO_SCHOOL') THEN $3 END,
               handed_over_to = CASE WHEN $2 = 'ALIGHTED' THEN $4 END,
               handover_relation = CASE WHEN $2 = 'ALIGHTED' THEN $5 END,
               marked_by = NULL, marked_by_staff_id = $6,
               mark_method = CASE WHEN $2 = 'EXPECTED' THEN NULL ELSE 'MANUAL' END,
               marked_client_at = $3
         WHERE trip_student_id = $1 $q$, t.sch)
        USING v_id, v_st, v_at, v_name, v_rel, c.staff_id;
    ELSE
      EXECUTE format($q$
        UPDATE %I.tr_trip_staff_rider SET status = $3,
               boarded_at = CASE WHEN $3 = 'BOARDED' THEN CASE WHEN status = 'BOARDED' THEN COALESCE(boarded_at, $4) ELSE $4 END
                                 WHEN $3 = 'ALIGHTED' THEN COALESCE(boarded_at, $4) END,
               alighted_at = CASE WHEN $3 = 'ALIGHTED' THEN $4 END,
               marked_by = NULL, marked_by_staff_id = $5,
               mark_method = CASE WHEN $3 = 'EXPECTED' THEN NULL ELSE 'MANUAL' END,
               marked_client_at = $4
         WHERE trip_id = $1 AND enrollment_id = $2 $q$, t.sch)
        USING t.trip_id, v_id, v_st, v_at, c.staff_id;
    END IF;
    v_n := v_n + 1;
  END LOOP;

  PERFORM transport_core._trip_stop_counts(t.sch, t.trip_id);
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'attendance',
    jsonb_build_object('trip_id', t.trip_id, 'saved', v_n, 'skipped', v_skip));
END $$;

-- "Arrived" at a stop, by the crew of a running trip (the app offers it when
-- the bus has no GPS): {client_uuid, trip_id, trip_date, client_at, stop_id,
-- latitude, longitude}. The first arrival stays; it is an event of the trip.
-- -> {trip_id, stop_id, status, actual_arrival_at, arrival_source}.
CREATE OR REPLACE FUNCTION transport_core.crew_stop_arrive(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; v_at timestamptz; v_stop bigint; s record; p record; v_name text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'stop_arrive');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  IF t.status <> 'IN_PROGRESS' THEN
    RAISE EXCEPTION 'TRIP_NOT_RUNNING: Trip % is not running.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  BEGIN
    v_stop := NULLIF(p_row->>'stop_id', '')::bigint;
  EXCEPTION WHEN OTHERS THEN v_stop := NULL;
  END;
  v_at := GREATEST(transport_core._crew_client_at(p_row), t.actual_start_at);
  EXECUTE format('SELECT ts.stop_id, ts.actual_arrival_at, ts.planned_at FROM %I.tr_trip_stop ts
                   WHERE ts.trip_id = $1 AND ts.stop_id = $2 FOR UPDATE', t.sch)
     INTO s USING t.trip_id, v_stop;
  IF s.stop_id IS NULL THEN
    RAISE EXCEPTION 'STOP_NOT_ON_TRIP: This stop is not on trip %. Refresh the trips.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  IF s.actual_arrival_at IS NULL THEN
    EXECUTE format($q$
      UPDATE %I.tr_trip_stop SET actual_arrival_at = $3,
             status = CASE WHEN status IN ('PENDING', 'APPROACHING') THEN 'ARRIVED' ELSE status END,
             arrival_source = 'MANUAL', marked_by_staff_id = $4   -- delay_minutes follows (a generated column)
       WHERE trip_id = $1 AND stop_id = $2 $q$, t.sch)
      USING t.trip_id, v_stop, v_at, c.staff_id;
    SELECT * INTO p FROM transport_core._crew_pos(p_row);
    SELECT sp.stop_name INTO v_name FROM public.tr_stop sp WHERE sp.stop_id = v_stop;
    EXECUTE format('INSERT INTO %I.tr_trip_event (inst_id, trip_id, event_type, severity, event_at, stop_id, latitude, longitude,
                                                  details, raised_by_staff_id)
                    VALUES ($1, $2, ''STOP_ARRIVED'', ''INFO'', $3, $4, $5, $6, $7, $8)', t.sch)
      USING c.ins, t.trip_id, v_at, v_stop, p.lat, p.lng, jsonb_build_object('source', 'APP', 'stop_name', v_name), c.staff_id;
  END IF;
  EXECUTE format('SELECT ts.status, ts.actual_arrival_at, ts.arrival_source FROM %I.tr_trip_stop ts WHERE ts.trip_id = $1 AND ts.stop_id = $2', t.sch)
     INTO s USING t.trip_id, v_stop;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'stop_arrive', jsonb_build_object(
    'trip_id', t.trip_id, 'stop_id', v_stop, 'status', s.status, 'actual_arrival_at', s.actual_arrival_at, 'arrival_source', s.arrival_source));
END $$;

-- A rider who is not on the trip's list: {client_uuid (the rider's too, so
-- the phone can mark them before it hears back), trip_id, trip_date,
-- client_at, rider_type OTHER_VEHICLE | NON_ENROLLED, student_id, stop_id
-- (a stop of the trip), extra_reason, extra_remarks (needed for OTHER)}.
-- OTHER_VEHICLE: a student with a bus enrollment that way that day (their
-- own bus, or route, is another); on their own trip that way, if not marked
-- yet, they become ABSENT. NON_ENROLLED: a student of the school with no
-- bus enrollment that way that day. Each only when the school allows it
-- (Transport Setup). A student already on the trip is not added again: the
-- answer is their place (existing).
-- -> {trip_student_id, rider_uuid, existing}.
CREATE OR REPLACE FUNCTION transport_core.crew_extra_rider_add(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; v_at timestamptz; v_type text; v_stu bigint; v_stop bigint;
  v_reason text; v_rem text; v_app text; v_name text; v_enr bigint; v_id bigint; v_had uuid; st record; v_ok boolean;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'extra_rider');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  PERFORM transport_core._crew_riders_open(t.status, t.trip_date, t.schedule_code);
  v_at := transport_core._crew_client_at(p_row);
  v_type := upper(btrim(COALESCE(p_row->>'rider_type', '')));
  BEGIN
    v_stu := NULLIF(p_row->>'student_id', '')::bigint;
    v_stop := NULLIF(p_row->>'stop_id', '')::bigint;
  EXCEPTION WHEN OTHERS THEN v_stu := NULL;
  END;
  IF v_type NOT IN ('OTHER_VEHICLE', 'NON_ENROLLED') OR v_stu IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  -- needs_approval (transport_37) through to_jsonb, so this file runs before 37 adds it
  SELECT s.allow_other_vehicle_riders, s.allow_non_enrolled_riders,
         COALESCE((to_jsonb(s)->>'extra_rider_needs_approval')::boolean, false) AS needs_approval
    INTO st FROM public.tr_settings s WHERE s.inst_id = c.ins;
  IF (v_type = 'OTHER_VEHICLE' AND st.allow_other_vehicle_riders IS FALSE)
     OR (v_type = 'NON_ENROLLED' AND st.allow_non_enrolled_riders IS FALSE) THEN
    RAISE EXCEPTION 'RIDERS_NOT_ALLOWED: The school does not allow riders %. Call the transport office.',
      CASE v_type WHEN 'OTHER_VEHICLE' THEN 'from another bus' ELSE 'who are not enrolled for the bus' END USING ERRCODE = 'P0001';
  END IF;
  v_reason := upper(btrim(COALESCE(p_row->>'extra_reason', '')));
  IF v_reason NOT IN ('OWN_BUS_BREAKDOWN', 'MISSED_OWN_BUS', 'PARENT_REQUEST', 'SCHOOL_EVENT', 'EMERGENCY', 'OTHER') THEN
    RAISE EXCEPTION 'REASON_REQUIRED: Choose why the student rides this bus.' USING ERRCODE = 'P0001';
  END IF;
  v_rem := left(NULLIF(btrim(COALESCE(p_row->>'extra_remarks', '')), ''), 500);
  IF v_reason = 'OTHER' AND v_rem IS NULL THEN
    RAISE EXCEPTION 'REMARKS_REQUIRED: Write why the student rides this bus.' USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I.tr_trip_stop WHERE trip_id = $1 AND stop_id = $2)', t.sch) INTO v_ok USING t.trip_id, v_stop;
  IF NOT v_ok THEN
    RAISE EXCEPTION 'STOP_NOT_ON_TRIP: Choose a stop of trip %.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  v_app := transport_core._crew_app_year(c.ins, t.sch);
  IF v_app IS NOT NULL AND to_regclass(format('%I.students', v_app)) IS NOT NULL THEN
    EXECUTE format('SELECT s.stuname FROM %I.students s WHERE s.stu_id = $1 AND s.ins_id = $2', v_app) INTO v_name USING v_stu, c.ins;
  END IF;
  IF v_name IS NULL THEN
    RAISE EXCEPTION 'STUDENT_NOT_FOUND: The student was not found. Search again.' USING ERRCODE = 'P0001';
  END IF;

  -- already on this trip: that place
  EXECUTE format('SELECT x.trip_student_id, x.client_uuid FROM %I.tr_trip_student x WHERE x.trip_id = $1 AND x.student_id = $2 FOR UPDATE', t.sch)
     INTO v_id, v_had USING t.trip_id, v_stu;
  IF v_id IS NOT NULL THEN
    IF v_had IS NULL THEN
      EXECUTE format('UPDATE %I.tr_trip_student SET client_uuid = $2 WHERE trip_student_id = $1', t.sch) USING v_id, v_uuid;
      v_had := v_uuid;
    END IF;
    RETURN transport_core._crew_done(v_uuid, c.staff_id, 'extra_rider',
      jsonb_build_object('trip_student_id', v_id, 'rider_uuid', v_had, 'existing', true));
  END IF;

  v_enr := transport_core._crew_enrollment(t.sch, c.ins, v_stu, t.trip_date, t.direction);
  IF v_type = 'OTHER_VEHICLE' AND v_enr IS NULL THEN
    RAISE EXCEPTION 'NOT_ENROLLED: % has no bus enrollment for this trip''s way that day. Add them as not enrolled.', v_name USING ERRCODE = 'P0001';
  ELSIF v_type = 'NON_ENROLLED' AND v_enr IS NOT NULL THEN
    RAISE EXCEPTION 'ENROLLED: % is enrolled for the bus. Add them as from another bus.', v_name USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('INSERT INTO %I.tr_trip_student (trip_id, enrollment_id, student_id, stop_id, status, rider_type, is_extra,
                                                    extra_reason, extra_remarks, client_uuid)
                  VALUES ($1, $2, $3, $4, ''EXPECTED'', $5, true, $6, $7, $8) RETURNING trip_student_id', t.sch)
     INTO v_id USING t.trip_id, CASE WHEN v_type = 'OTHER_VEHICLE' THEN v_enr END, v_stu, v_stop, v_type, v_reason, v_rem, v_uuid;
  -- the school wants the office to approve such riders (Crew Requests, transport_37)
  IF st.needs_approval THEN
    EXECUTE format('UPDATE %I.tr_trip_student SET approval_status = ''PENDING'' WHERE trip_student_id = $1', t.sch) USING v_id;
  END IF;
  -- on their own bus that way that day, not marked yet: absent there
  IF v_type = 'OTHER_VEHICLE' THEN
    EXECUTE format($q$
      UPDATE %1$I.tr_trip_student o SET status = 'ABSENT', boarded_at = NULL, alighted_at = NULL, marked_by = NULL,
             marked_by_staff_id = $4, mark_method = 'MANUAL', marked_client_at = $5
        FROM %1$I.tr_trip t2
       WHERE t2.trip_id = o.trip_id AND o.student_id = $1 AND o.trip_id <> $2 AND t2.trip_date = $3
         AND t2.direction = $6 AND t2.status <> 'CANCELLED' AND o.status = 'EXPECTED' $q$, t.sch)
      USING v_stu, t.trip_id, t.trip_date, c.staff_id, v_at, t.direction;
  END IF;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'extra_rider',
    jsonb_build_object('trip_student_id', v_id, 'rider_uuid', v_uuid, 'existing', false));
END $$;

-- The students one can add to a trip (not a write; with signal only):
-- {trip_id, trip_date, scope OTHER_VEHICLE | NON_ENROLLED, query (a name, or
-- the start of an admission number; 2 letters at least)}. OTHER_VEHICLE:
-- students with a bus enrollment that way that day, with the trip they are
-- on; NON_ENROLLED: the school's active students with none. Never one
-- already on the trip; 25 at most.
-- -> {scope, students: [{student_id, enrollment_id, adm_no, name, class,
--     route_code, stop_id (their stop, when this trip calls at it),
--     stop_name, on_trip_code, on_vehicle_code, on_status}]}.
CREATE OR REPLACE FUNCTION transport_core.crew_rider_search(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_scope text; v_q text; v_app text; v_out jsonb; st record;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  v_scope := upper(btrim(COALESCE(p_row->>'scope', '')));
  IF v_scope NOT IN ('OTHER_VEHICLE', 'NON_ENROLLED') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  SELECT s.allow_other_vehicle_riders, s.allow_non_enrolled_riders INTO st FROM public.tr_settings s WHERE s.inst_id = c.ins;
  IF (v_scope = 'OTHER_VEHICLE' AND st.allow_other_vehicle_riders IS FALSE)
     OR (v_scope = 'NON_ENROLLED' AND st.allow_non_enrolled_riders IS FALSE) THEN
    RAISE EXCEPTION 'RIDERS_NOT_ALLOWED: The school does not allow riders %.',
      CASE v_scope WHEN 'OTHER_VEHICLE' THEN 'from another bus' ELSE 'who are not enrolled for the bus' END USING ERRCODE = 'P0001';
  END IF;
  v_q := lower(btrim(COALESCE(p_row->>'query', '')));
  v_app := transport_core._crew_app_year(c.ins, t.sch);
  IF length(v_q) < 2 OR v_app IS NULL OR to_regclass(format('%I.students', v_app)) IS NULL THEN
    RETURN jsonb_build_object('scope', v_scope, 'students', '[]'::jsonb);
  END IF;
  IF v_scope = 'OTHER_VEHICLE' THEN
    EXECUTE format($q$
      SELECT COALESCE(jsonb_agg(q.j ORDER BY q.n), '[]'::jsonb) FROM (
        SELECT s.stuname AS n, jsonb_build_object('student_id', e.student_id, 'enrollment_id', e.enrollment_id,
                 'adm_no', s.stuadmno, 'name', s.stuname, 'class', s.stuclass, 'route_code', r.route_code,
                 'stop_id', CASE WHEN EXISTS (SELECT 1 FROM %1$I.tr_trip_stop h WHERE h.trip_id = $1 AND h.stop_id = p.stop_id) THEN p.stop_id END,
                 'stop_name', p.stop_name, 'on_trip_code', w.code, 'on_vehicle_code', w.vcode, 'on_status', w.status) AS j
          FROM %1$I.tr_student_enrollment e
          JOIN %2$I.students s ON s.stu_id = e.student_id
          JOIN public.tr_route r ON r.route_id = e.route_id
          LEFT JOIN public.tr_stop p ON p.stop_id = CASE WHEN $4 = 'PICKUP' THEN e.pickup_stop_id ELSE e.drop_stop_id END
          LEFT JOIN LATERAL (
            SELECT sc.schedule_code AS code, v.vehicle_code AS vcode, o.status
              FROM %1$I.tr_trip_student o JOIN %1$I.tr_trip t2 ON t2.trip_id = o.trip_id
              JOIN %1$I.tr_trip_schedule sc ON sc.schedule_id = t2.schedule_id
              JOIN public.tr_vehicle v ON v.vehicle_id = t2.vehicle_id
             WHERE o.student_id = e.student_id AND t2.trip_date = $3 AND t2.direction = $4 AND t2.status <> 'CANCELLED'
             ORDER BY t2.trip_id LIMIT 1) w ON true
         WHERE e.inst_id = $2 AND e.status = 'ACTIVE' AND $3 >= e.start_date AND (e.end_date IS NULL OR $3 <= e.end_date)
           AND e.service_type IN ('BOTH', $4)
           AND NOT EXISTS (SELECT 1 FROM %1$I.tr_trip_student x WHERE x.trip_id = $1 AND x.student_id = e.student_id)
           AND (strpos(lower(s.stuname), $5) > 0 OR starts_with(lower(COALESCE(s.stuadmno, '')), $5))
         ORDER BY s.stuname LIMIT 25) q $q$, t.sch, v_app)
      INTO v_out USING t.trip_id, c.ins, t.trip_date, t.direction, v_q;
  ELSE
    EXECUTE format($q$
      SELECT COALESCE(jsonb_agg(q.j ORDER BY q.n), '[]'::jsonb) FROM (
        SELECT s.stuname AS n, jsonb_build_object('student_id', s.stu_id, 'adm_no', s.stuadmno, 'name', s.stuname, 'class', s.stuclass) AS j
          FROM %2$I.students s
         WHERE s.ins_id = $2 AND COALESCE(s.activestatus, 1) = 1 AND s.terminateddate IS NULL
           AND NOT EXISTS (SELECT 1 FROM %1$I.tr_student_enrollment e
                            WHERE e.student_id = s.stu_id AND e.status = 'ACTIVE' AND $3 >= e.start_date
                              AND (e.end_date IS NULL OR $3 <= e.end_date) AND e.service_type IN ('BOTH', $4))
           AND NOT EXISTS (SELECT 1 FROM %1$I.tr_trip_student x WHERE x.trip_id = $1 AND x.student_id = s.stu_id)
           AND (strpos(lower(s.stuname), $5) > 0 OR starts_with(lower(COALESCE(s.stuadmno, '')), $5))
         ORDER BY s.stuname LIMIT 25) q $q$, t.sch, v_app)
      INTO v_out USING t.trip_id, c.ins, t.trip_date, t.direction, v_q;
  END IF;
  RETURN jsonb_build_object('scope', v_scope, 'students', v_out);
END $$;

-- ---------------------------------------------------------------------
-- 5. Public wrappers and the request gate
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tr_crew_attendance_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_attendance_save(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_stop_arrive(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_stop_arrive(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_extra_rider_add(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_extra_rider_add(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_rider_search(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_rider_search(p_token, p_row) $$;

REVOKE ALL ON FUNCTION public.tr_crew_attendance_save(text, jsonb), public.tr_crew_stop_arrive(text, jsonb),
                       public.tr_crew_extra_rider_add(text, jsonb), public.tr_crew_rider_search(text, jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_crew_attendance_save(text, jsonb), public.tr_crew_stop_arrive(text, jsonb),
                          public.tr_crew_extra_rider_add(text, jsonb), public.tr_crew_rider_search(text, jsonb)
  TO anon, authenticated;

-- The crew app has no staff or parent session; each tr_crew_* function
-- checks the crew token itself (transport_33, section 7).
SELECT transport_core._gate_open(ARRAY['tr_crew_attendance_save', 'tr_crew_stop_arrive', 'tr_crew_extra_rider_add',
                                       'tr_crew_rider_search']);

-- As at the end of files 02, 33 and 35.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

COMMIT;
