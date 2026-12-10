-- =====================================================================
--  SCHOOL TRANSPORT - the crew app (FIT Transport Crew), part 4: leave,
--  fuel, vehicle service, alternate vehicle and the crew member's own
--  records; the office's Crew Requests  (docs/DRIVER_APP_DESIGN.md, phase 4)
--
--  The crew apply and report from the app; the office decides on the
--  desktop (menu Crew Requests: transport_38 shows it to the Admins).
--
--    public.tr_settings         extra_rider_needs_approval (transport_36's
--                               riders added on the app wait for the office)
--    public.tr_vehicle_service  a record's status (REPORTED by the crew,
--                               IN_WORKSHOP, COMPLETED, CANCELLED), expected
--                               ready date, completed on, bill and photos,
--                               who reported it, the office's check
--                               (verify_status), client_uuid. A vehicle in the
--                               workshop is UNDER_REPAIR, and ACTIVE again
--                               when its last workshop visit closes.
--  Every year schema:
--    tr_staff_leave             leave type, half day, applied by (the crew),
--                               the office's decision, status CANCELLED,
--                               client_uuid
--    tr_fuel_log                trip, station, payment mode, full tank, bill
--                               and meter photos, the office's check,
--                               client_uuid
--    tr_trip                    original_vehicle_id: the usual bus of a trip
--                               run by an alternate one
--    tr_trip_student            approval_status of a rider the crew added
--    tr_vehicle_change_request  new: an alternate vehicle asked for (dates,
--                               schedules, reason); the office approves it
--                               with the vehicle, which then runs the trips
--
--  Records written by the office (the Vehicles screen's Service and Fuel
--  tabs, leave entered by hand) are verified / approved as they are made.
--
--  Crew functions (public, any client; the crew token is the check; each
--  write takes a client_uuid and a repeat returns the first answer):
--    tr_crew_leave_save, tr_crew_leave_cancel, tr_crew_fuel_save,
--    tr_crew_service_save, tr_crew_service_update,
--    tr_crew_vehicle_change_save, tr_crew_vehicle_change_cancel  (token, row)
--    tr_crew_requests(token)         their leave, fuel, services, vehicle
--                                    changes, and the vehicles to choose
--    tr_crew_history(token, month)   their trips and km of a month, km by
--                                    month, expenses, document expiry dates
--  Desktop (menu Crew Requests):
--    tr_crew_requests_admin(token, row)  the requests of one kind, and how
--                                        many of each wait
--    tr_crew_request_decide(token, row)  approve, reject, verify ...
--
--  Errors are 'CODE: message', as in transport_33 to 36.
--
--  Safe to run again.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Rules, and the service records (public)
-- ---------------------------------------------------------------------
ALTER TABLE public.tr_settings
  ADD COLUMN IF NOT EXISTS extra_rider_needs_approval boolean NOT NULL DEFAULT false;

ALTER TABLE public.tr_vehicle_service
  ADD COLUMN IF NOT EXISTS status               varchar(12) NOT NULL DEFAULT 'COMPLETED',
  ADD COLUMN IF NOT EXISTS expected_ready_date  date,
  ADD COLUMN IF NOT EXISTS completed_on         date,
  ADD COLUMN IF NOT EXISTS bill_no              varchar(40),
  ADD COLUMN IF NOT EXISTS bill_photo_url       text,
  ADD COLUMN IF NOT EXISTS photo_url            text,
  ADD COLUMN IF NOT EXISTS reported_by_staff_id bigint REFERENCES public.tr_staff(staff_id),
  ADD COLUMN IF NOT EXISTS verify_status        varchar(10) NOT NULL DEFAULT 'VERIFIED',
  ADD COLUMN IF NOT EXISTS verified_by          bigint,
  ADD COLUMN IF NOT EXISTS verified_at          timestamptz,
  ADD COLUMN IF NOT EXISTS verify_remarks       text,
  ADD COLUMN IF NOT EXISTS client_uuid          uuid,
  ADD COLUMN IF NOT EXISTS client_at            timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_service_status' AND conrelid = 'public.tr_vehicle_service'::regclass) THEN
    ALTER TABLE public.tr_vehicle_service ADD CONSTRAINT ck_service_status
      CHECK (status IN ('REPORTED', 'IN_WORKSHOP', 'COMPLETED', 'CANCELLED'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_service_verify' AND conrelid = 'public.tr_vehicle_service'::regclass) THEN
    ALTER TABLE public.tr_vehicle_service ADD CONSTRAINT ck_service_verify
      CHECK (verify_status IN ('PENDING', 'VERIFIED', 'REJECTED'));
  END IF;
END $$;
CREATE UNIQUE INDEX IF NOT EXISTS uq_service_client ON public.tr_vehicle_service (client_uuid) WHERE client_uuid IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_service_open ON public.tr_vehicle_service (vehicle_id) WHERE status IN ('REPORTED', 'IN_WORKSHOP');

-- A vehicle at the workshop is not on the road: UNDER_REPAIR while a record
-- of it is IN_WORKSHOP, ACTIVE again when the last one closes. A problem only
-- REPORTED leaves the vehicle as it is (a loose mirror does not stop a bus);
-- a vehicle the office set otherwise (INACTIVE, ...) is left alone.
CREATE OR REPLACE FUNCTION transport_core.fn_service_vehicle_status()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  IF NEW.status = 'IN_WORKSHOP' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'IN_WORKSHOP') THEN
    UPDATE public.tr_vehicle SET status = 'UNDER_REPAIR' WHERE vehicle_id = NEW.vehicle_id AND status = 'ACTIVE';
  ELSIF TG_OP = 'UPDATE' AND OLD.status = 'IN_WORKSHOP' AND NEW.status <> 'IN_WORKSHOP'
        AND NOT EXISTS (SELECT 1 FROM public.tr_vehicle_service s
                         WHERE s.vehicle_id = NEW.vehicle_id AND s.service_id <> NEW.service_id AND s.status = 'IN_WORKSHOP') THEN
    UPDATE public.tr_vehicle SET status = 'ACTIVE' WHERE vehicle_id = NEW.vehicle_id AND status = 'UNDER_REPAIR';
  END IF;
  RETURN NEW;
END $$;
CREATE OR REPLACE TRIGGER trg_service_vehicle_status AFTER INSERT OR UPDATE OF status ON public.tr_vehicle_service
  FOR EACH ROW EXECUTE FUNCTION transport_core.fn_service_vehicle_status();

-- ---------------------------------------------------------------------
-- 2. Every year schema
-- ---------------------------------------------------------------------
DO $$
DECLARE s text; v_tbl regclass; v_con text;
BEGIN
  FOR s IN SELECT nspname FROM pg_namespace WHERE nspname ~ '^transport\d{8}$' ORDER BY nspname LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip', s)) IS NULL;

    -- leave: applied on the app, decided by the office (one entered there is approved)
    IF to_regclass(format('%I.tr_staff_leave', s)) IS NOT NULL THEN
      v_tbl := format('%I.tr_staff_leave', s)::regclass;
      EXECUTE format('ALTER TABLE %I.tr_staff_leave
        ADD COLUMN IF NOT EXISTS leave_type          varchar(12) NOT NULL DEFAULT ''CASUAL'',
        ADD COLUMN IF NOT EXISTS half_day            boolean     NOT NULL DEFAULT false,
        ADD COLUMN IF NOT EXISTS applied_by_staff_id bigint REFERENCES public.tr_staff(staff_id),
        ADD COLUMN IF NOT EXISTS decided_by          bigint,
        ADD COLUMN IF NOT EXISTS decided_at          timestamptz,
        ADD COLUMN IF NOT EXISTS decision_remarks    text,
        ADD COLUMN IF NOT EXISTS client_uuid         uuid,
        ADD COLUMN IF NOT EXISTS client_at           timestamptz', s);
      FOR v_con IN SELECT k.conname FROM pg_constraint k
                     JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
                    WHERE k.conrelid = v_tbl AND k.contype = 'c' AND cardinality(k.conkey) = 1
                      AND a.attname = 'status' AND k.conname <> 'ck_leave_status' LOOP
        EXECUTE format('ALTER TABLE %I.tr_staff_leave DROP CONSTRAINT %I', s, v_con);
      END LOOP;
      IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_leave_status' AND conrelid = v_tbl) THEN
        EXECUTE format('ALTER TABLE %I.tr_staff_leave ADD CONSTRAINT ck_leave_status
          CHECK (status IN (''APPLIED'', ''APPROVED'', ''REJECTED'', ''CANCELLED''))', s);
      END IF;
      IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_leave_type' AND conrelid = v_tbl) THEN
        EXECUTE format('ALTER TABLE %I.tr_staff_leave ADD CONSTRAINT ck_leave_type
          CHECK (leave_type IN (''CASUAL'', ''SICK'', ''EARNED'', ''EMERGENCY'', ''OTHER''))', s);
      END IF;
      IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_leave_half_day' AND conrelid = v_tbl) THEN
        EXECUTE format('ALTER TABLE %I.tr_staff_leave ADD CONSTRAINT ck_leave_half_day CHECK (NOT half_day OR from_date = to_date)', s);
      END IF;
      EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uq_leave_client ON %I.tr_staff_leave (client_uuid) WHERE client_uuid IS NOT NULL', s);
      EXECUTE format('CREATE INDEX IF NOT EXISTS ix_leave_staff ON %I.tr_staff_leave (staff_id, from_date)', s);
    END IF;

    -- fuel: entered on the app, checked by the office (one entered there is verified)
    IF to_regclass(format('%I.tr_fuel_log', s)) IS NOT NULL THEN
      v_tbl := format('%I.tr_fuel_log', s)::regclass;
      EXECUTE format('ALTER TABLE %1$I.tr_fuel_log
        ADD COLUMN IF NOT EXISTS trip_id            bigint REFERENCES %1$I.tr_trip(trip_id) ON DELETE SET NULL,
        ADD COLUMN IF NOT EXISTS fuel_station       varchar(120),
        ADD COLUMN IF NOT EXISTS payment_mode       varchar(12),
        ADD COLUMN IF NOT EXISTS is_full_tank       boolean     NOT NULL DEFAULT true,
        ADD COLUMN IF NOT EXISTS bill_photo_url     text,
        ADD COLUMN IF NOT EXISTS odometer_photo_url text,
        ADD COLUMN IF NOT EXISTS verify_status      varchar(10) NOT NULL DEFAULT ''VERIFIED'',
        ADD COLUMN IF NOT EXISTS verified_by        bigint,
        ADD COLUMN IF NOT EXISTS verified_at        timestamptz,
        ADD COLUMN IF NOT EXISTS verify_remarks     text,
        ADD COLUMN IF NOT EXISTS client_uuid        uuid,
        ADD COLUMN IF NOT EXISTS client_at          timestamptz', s);
      IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_fuel_payment' AND conrelid = v_tbl) THEN
        EXECUTE format('ALTER TABLE %I.tr_fuel_log ADD CONSTRAINT ck_fuel_payment
          CHECK (payment_mode IN (''CASH'', ''CARD'', ''UPI'', ''FUEL_CARD'', ''CREDIT''))', s);
      END IF;
      IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_fuel_verify' AND conrelid = v_tbl) THEN
        EXECUTE format('ALTER TABLE %I.tr_fuel_log ADD CONSTRAINT ck_fuel_verify
          CHECK (verify_status IN (''PENDING'', ''VERIFIED'', ''REJECTED''))', s);
      END IF;
      EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uq_fuel_client ON %I.tr_fuel_log (client_uuid) WHERE client_uuid IS NOT NULL', s);
    END IF;

    -- a trip run by an alternate vehicle keeps its usual one
    EXECUTE format('ALTER TABLE %I.tr_trip ADD COLUMN IF NOT EXISTS original_vehicle_id bigint REFERENCES public.tr_vehicle(vehicle_id)', s);

    -- a rider the crew added, when the school wants the office to approve it (transport_36)
    IF to_regclass(format('%I.tr_trip_student', s)) IS NOT NULL THEN
      EXECUTE format('ALTER TABLE %I.tr_trip_student
        ADD COLUMN IF NOT EXISTS approval_status  varchar(10) NOT NULL DEFAULT ''NA'',
        ADD COLUMN IF NOT EXISTS approved_by      bigint,
        ADD COLUMN IF NOT EXISTS approved_at      timestamptz,
        ADD COLUMN IF NOT EXISTS approval_remarks text', s);
      IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_student_approval' AND conrelid = format('%I.tr_trip_student', s)::regclass) THEN
        EXECUTE format('ALTER TABLE %I.tr_trip_student ADD CONSTRAINT ck_trip_student_approval
          CHECK (approval_status IN (''NA'', ''PENDING'', ''APPROVED'', ''REJECTED''))', s);
      END IF;
    END IF;

    -- an alternate vehicle asked for: the crew ask, the office approves with the vehicle
    IF to_regclass(format('%I.tr_vehicle_change_request', s)) IS NULL THEN
      EXECUTE format($t$CREATE TABLE %1$I.tr_vehicle_change_request (
        change_id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        inst_id               bigint      NOT NULL,
        original_vehicle_id   bigint      NOT NULL REFERENCES public.tr_vehicle(vehicle_id),
        alternate_vehicle_id  bigint      REFERENCES public.tr_vehicle(vehicle_id),
        from_date             date        NOT NULL,
        to_date               date        NOT NULL,
        schedule_ids          bigint[],
        reason_code           varchar(20) NOT NULL
                              CHECK (reason_code IN ('SERVICE', 'BREAKDOWN', 'ACCIDENT', 'DOC_EXPIRED', 'NO_DRIVER', 'OTHER')),
        service_id            bigint      REFERENCES public.tr_vehicle_service(service_id),
        remarks               text,
        requested_by_staff_id bigint      REFERENCES public.tr_staff(staff_id),
        requested_by_user     bigint,
        status                varchar(10) NOT NULL DEFAULT 'REQUESTED'
                              CHECK (status IN ('REQUESTED', 'APPROVED', 'REJECTED', 'CANCELLED', 'CLOSED')),
        decided_by            bigint,
        decided_at            timestamptz,
        decision_remarks      text,
        trips_changed         integer,
        client_uuid           uuid        UNIQUE,
        client_at             timestamptz,
        created_at            timestamptz NOT NULL DEFAULT now(),
        updated_at            timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT ck_vcr_dates CHECK (to_date >= from_date),
        CONSTRAINT ck_vcr_alt   CHECK (status NOT IN ('APPROVED', 'CLOSED') OR alternate_vehicle_id IS NOT NULL),
        CONSTRAINT ck_vcr_diff  CHECK (alternate_vehicle_id IS NULL OR alternate_vehicle_id <> original_vehicle_id),
        CONSTRAINT ck_vcr_other CHECK (reason_code <> 'OTHER' OR remarks IS NOT NULL))$t$, s);
      EXECUTE format('CREATE INDEX ix_vcr_vehicle ON %I.tr_vehicle_change_request (original_vehicle_id, from_date)', s);
      EXECUTE format('CREATE TRIGGER trg_tr_vehicle_change_request_upd BEFORE UPDATE ON %I.tr_vehicle_change_request
                      FOR EACH ROW EXECUTE FUNCTION transport_core.fn_set_updated_at()', s);
      EXECUTE format('ALTER TABLE %I.tr_vehicle_change_request ENABLE ROW LEVEL SECURITY', s);
      EXECUTE format('REVOKE ALL ON TABLE %I.tr_vehicle_change_request FROM PUBLIC, anon, authenticated', s);
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 3. Helpers
-- ---------------------------------------------------------------------
-- A day from the row (NULL when blank; BAD_DATE when not a date).
CREATE OR REPLACE FUNCTION transport_core._crew_day(p_row jsonb, p_key text)
RETURNS date LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  RETURN NULLIF(btrim(p_row->>p_key), '')::date;
EXCEPTION WHEN OTHERS THEN
  RAISE EXCEPTION 'BAD_DATE: A date is not valid. Update the app and try again.' USING ERRCODE = 'P0001';
END $$;

-- Some text from the row, trimmed and cut to [p_max]; NULL when blank.
CREATE OR REPLACE FUNCTION transport_core._crew_text(p_row jsonb, p_key text, p_max integer)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT left(NULLIF(btrim(COALESCE(p_row->>p_key, '')), ''), p_max)
$$;

-- A yes / no from the row, [p_default] when missing.
CREATE OR REPLACE FUNCTION transport_core._crew_bool(p_row jsonb, p_key text, p_default boolean)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  RETURN COALESCE(NULLIF(btrim(p_row->>p_key), '')::boolean, p_default);
EXCEPTION WHEN OTHERS THEN
  RETURN p_default;
END $$;

-- The year schema of a day, or NO_YEAR.
CREATE OR REPLACE FUNCTION transport_core._crew_year_of(p_ins bigint, p_day date)
RETURNS text LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  RETURN transport_core._date_year(p_ins::integer, p_day);
EXCEPTION WHEN OTHERS THEN
  RAISE EXCEPTION 'NO_YEAR: No academic year of the school covers %. Ask the transport office.', to_char(p_day, 'DD-MM-YYYY') USING ERRCODE = 'P0001';
END $$;

-- The school's academic year (institutionyear.iyr_id) that covers a day, or NO_YEAR.
CREATE OR REPLACE FUNCTION transport_core._crew_iyr(p_ins bigint, p_day date)
RETURNS integer LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v integer;
BEGIN
  SELECT iy.iyr_id INTO v FROM public.institutionyear iy
   WHERE iy.ins_id = p_ins AND p_day BETWEEN iy.iyrstadate AND iy.iyrenddate
   ORDER BY iy.iyrstadate DESC LIMIT 1;
  IF v IS NULL THEN
    RAISE EXCEPTION 'NO_YEAR: No academic year of the school covers %. Ask the transport office.', to_char(p_day, 'DD-MM-YYYY') USING ERRCODE = 'P0001';
  END IF;
  RETURN v;
END $$;

-- The year schemas a crew member's requests are in: today's year, and the
-- next one when it is set up (leave or a vehicle change just after the year
-- ends). The newest first.
CREATE OR REPLACE FUNCTION transport_core._crew_years(p_ins bigint)
RETURNS text[] LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v text[] := '{}'; d date; s text;
BEGIN
  FOREACH d IN ARRAY ARRAY[transport_core._today() + 90, transport_core._today()] LOOP
    BEGIN
      s := transport_core._date_year(p_ins::integer, d);
      IF NOT s = ANY (v) THEN v := v || s; END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END LOOP;
  RETURN v;
END $$;

-- A vehicle of the school, or VEHICLE_REQUIRED.
CREATE OR REPLACE FUNCTION transport_core._crew_vehicle(p_ins bigint, p_id bigint)
RETURNS public.tr_vehicle LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v public.tr_vehicle;
BEGIN
  SELECT * INTO v FROM public.tr_vehicle WHERE vehicle_id = p_id AND inst_id = p_ins;
  IF NOT FOUND OR v.status IN ('SOLD', 'SCRAPPED') THEN
    RAISE EXCEPTION 'VEHICLE_REQUIRED: Choose the vehicle.' USING ERRCODE = 'P0001';
  END IF;
  RETURN v;
END $$;

-- A staff member's name (NULL for none).
CREATE OR REPLACE FUNCTION transport_core._staff_name(p_id bigint)
RETURNS text LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT f.full_name FROM public.tr_staff f WHERE f.staff_id = p_id
$$;

-- A desktop user's name (NULL for none).
CREATE OR REPLACE FUNCTION transport_core._user_name(p_id bigint)
RETURNS text LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT COALESCE(NULLIF(btrim(u.usename), ''), u.usemail) FROM public.institutionusers u WHERE u.use_id = p_id LIMIT 1
$$;

-- As the app lists them.
CREATE OR REPLACE FUNCTION transport_core._leave_json(p_sch text, p_id bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v jsonb;
BEGIN
  EXECUTE format('SELECT jsonb_build_object(''staff_leave_id'', l.staff_leave_id, ''leave_uuid'', l.client_uuid,
                    ''from_date'', l.from_date, ''to_date'', l.to_date, ''leave_type'', l.leave_type, ''half_day'', l.half_day,
                    ''reason'', l.reason, ''status'', l.status, ''decision_remarks'', l.decision_remarks, ''decided_at'', l.decided_at,
                    ''applied_at'', l.created_at)
                    FROM %I.tr_staff_leave l WHERE l.staff_leave_id = $1', p_sch) INTO v USING p_id;
  RETURN v;
END $$;

CREATE OR REPLACE FUNCTION transport_core._fuel_json(p_sch text, p_id bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v jsonb;
BEGIN
  EXECUTE format('SELECT jsonb_build_object(''fuel_log_id'', f.fuel_log_id, ''fuel_uuid'', f.client_uuid, ''vehicle_id'', f.vehicle_id,
                    ''vehicle_code'', v.vehicle_code, ''trip_id'', f.trip_id, ''fill_date'', f.fill_date, ''quantity'', f.quantity,
                    ''rate'', f.rate, ''amount'', f.amount, ''odometer_km'', f.odometer_km, ''bill_no'', f.bill_no,
                    ''fuel_station'', f.fuel_station, ''payment_mode'', f.payment_mode, ''is_full_tank'', f.is_full_tank,
                    ''verify_status'', f.verify_status, ''verify_remarks'', f.verify_remarks)
                    FROM %I.tr_fuel_log f JOIN public.tr_vehicle v ON v.vehicle_id = f.vehicle_id WHERE f.fuel_log_id = $1', p_sch)
     INTO v USING p_id;
  RETURN v;
END $$;

CREATE OR REPLACE FUNCTION transport_core._service_json(p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
  SELECT jsonb_build_object('service_id', s.service_id, 'service_uuid', s.client_uuid, 'vehicle_id', s.vehicle_id,
           'vehicle_code', v.vehicle_code, 'service_type', s.service_type, 'service_date', s.service_date, 'status', s.status,
           'description', s.description, 'odometer_km', s.odometer_km, 'workshop', s.workshop, 'amount', s.amount,
           'expected_ready_date', s.expected_ready_date, 'completed_on', s.completed_on, 'next_due_date', s.next_due_date,
           'next_due_km', s.next_due_km, 'downtime_days', s.downtime_days, 'bill_no', s.bill_no,
           'verify_status', s.verify_status, 'verify_remarks', s.verify_remarks, 'mine', s.reported_by_staff_id IS NOT NULL)
    FROM public.tr_vehicle_service s JOIN public.tr_vehicle v ON v.vehicle_id = s.vehicle_id
   WHERE s.service_id = p_id
$$;

CREATE OR REPLACE FUNCTION transport_core._vcr_json(p_sch text, p_id bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v jsonb;
BEGIN
  EXECUTE format('SELECT jsonb_build_object(''change_id'', c.change_id, ''change_uuid'', c.client_uuid,
                    ''original_vehicle_id'', c.original_vehicle_id, ''original_vehicle_code'', o.vehicle_code,
                    ''alternate_vehicle_id'', c.alternate_vehicle_id, ''alternate_vehicle_code'', a.vehicle_code,
                    ''from_date'', c.from_date, ''to_date'', c.to_date, ''schedule_ids'', to_jsonb(c.schedule_ids),
                    ''schedule_codes'', (SELECT jsonb_agg(sc.schedule_code ORDER BY sc.planned_start) FROM %1$I.tr_trip_schedule sc
                                          WHERE sc.schedule_id = ANY (c.schedule_ids)),
                    ''reason_code'', c.reason_code, ''remarks'', c.remarks, ''status'', c.status,
                    ''decision_remarks'', c.decision_remarks, ''decided_at'', c.decided_at, ''trips_changed'', c.trips_changed)
                    FROM %1$I.tr_vehicle_change_request c
                    JOIN public.tr_vehicle o ON o.vehicle_id = c.original_vehicle_id
                    LEFT JOIN public.tr_vehicle a ON a.vehicle_id = c.alternate_vehicle_id
                   WHERE c.change_id = $1', p_sch) INTO v USING p_id;
  RETURN v;
END $$;

-- ---------------------------------------------------------------------
-- 4. Leave
-- ---------------------------------------------------------------------
-- Apply for leave: {client_uuid, client_at, from_date, to_date, leave_type
-- CASUAL | SICK | EARNED | EMERGENCY | OTHER, half_day, reason}. From 30
-- days back to 180 days ahead, 60 days at most, within one academic year,
-- not over leave already applied for or approved; a half day is one day.
-- -> the leave (APPLIED).
CREATE OR REPLACE FUNCTION transport_core.crew_leave_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_seen jsonb; v_from date; v_to date; v_type text; v_half boolean; v_reason text;
  v_sch text; v_other text; v_id bigint; v_today date := transport_core._today();
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'leave');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  v_from := transport_core._crew_day(p_row, 'from_date');
  v_to := COALESCE(transport_core._crew_day(p_row, 'to_date'), v_from);
  IF v_from IS NULL THEN
    RAISE EXCEPTION 'DATES_REQUIRED: Choose the days of leave.' USING ERRCODE = 'P0001';
  END IF;
  IF v_to < v_from THEN
    RAISE EXCEPTION 'BAD_DATES: The last day is before the first.' USING ERRCODE = 'P0001';
  END IF;
  IF v_from < v_today - 30 OR v_to > v_today + 180 THEN
    RAISE EXCEPTION 'BAD_DATES: Leave can be from 30 days back to 6 months ahead.' USING ERRCODE = 'P0001';
  END IF;
  IF v_to - v_from >= 60 THEN
    RAISE EXCEPTION 'BAD_DATES: Apply for at most 60 days at a time.' USING ERRCODE = 'P0001';
  END IF;
  v_type := upper(COALESCE(transport_core._crew_text(p_row, 'leave_type', 12), ''));
  IF v_type NOT IN ('CASUAL', 'SICK', 'EARNED', 'EMERGENCY', 'OTHER') THEN
    RAISE EXCEPTION 'TYPE_REQUIRED: Choose the kind of leave.' USING ERRCODE = 'P0001';
  END IF;
  v_half := transport_core._crew_bool(p_row, 'half_day', false);
  IF v_half AND v_to <> v_from THEN
    RAISE EXCEPTION 'BAD_DATES: A half day is one day.' USING ERRCODE = 'P0001';
  END IF;
  v_reason := transport_core._crew_text(p_row, 'reason', 500);
  IF v_reason IS NULL THEN
    RAISE EXCEPTION 'REASON_REQUIRED: Write why.' USING ERRCODE = 'P0001';
  END IF;
  v_sch := transport_core._crew_year_of(c.ins, v_from);
  IF transport_core._crew_year_of(c.ins, v_to) <> v_sch THEN
    RAISE EXCEPTION 'BAD_DATES: The academic year ends in between. Apply for each year separately.' USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('SELECT to_char(l.from_date, ''DD-MM-YYYY'') FROM %I.tr_staff_leave l
                   WHERE l.staff_id = $1 AND l.status IN (''APPLIED'', ''APPROVED'') AND l.from_date <= $3 AND l.to_date >= $2
                   ORDER BY l.from_date LIMIT 1', v_sch) INTO v_other USING c.staff_id, v_from, v_to;
  IF v_other IS NOT NULL THEN
    RAISE EXCEPTION 'LEAVE_OVERLAP: You already have leave from %.', v_other USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('INSERT INTO %I.tr_staff_leave (inst_id, staff_id, from_date, to_date, reason, status, leave_type, half_day,
                                                  applied_by_staff_id, client_uuid, client_at)
                  VALUES ($1, $2, $3, $4, $5, ''APPLIED'', $6, $7, $2, $8, $9) RETURNING staff_leave_id', v_sch)
     INTO v_id USING c.ins, c.staff_id, v_from, v_to, v_reason, v_type, v_half, v_uuid, transport_core._crew_raw_at(p_row);
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'leave', transport_core._leave_json(v_sch, v_id));
END $$;

-- Cancel leave the office has not decided on: {client_uuid, from_date (its
-- year), staff_leave_id or leave_uuid (applied on this phone, not sent
-- back yet)}. -> the leave (CANCELLED).
CREATE OR REPLACE FUNCTION transport_core.crew_leave_cancel(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_seen jsonb; v_sch text; v_id bigint; v_lid bigint; v_luuid uuid; v_status text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'leave_cancel');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  v_sch := transport_core._crew_year_of(c.ins, COALESCE(transport_core._crew_day(p_row, 'from_date'), transport_core._today()));
  BEGIN
    v_lid := NULLIF(p_row->>'staff_leave_id', '')::bigint;
    v_luuid := NULLIF(p_row->>'leave_uuid', '')::uuid;
  EXCEPTION WHEN OTHERS THEN v_lid := NULL; v_luuid := NULL;
  END;
  EXECUTE format('SELECT l.staff_leave_id, l.status FROM %I.tr_staff_leave l
                   WHERE l.staff_id = $1 AND (l.staff_leave_id = $2 OR l.client_uuid = $3) FOR UPDATE', v_sch)
     INTO v_id, v_status USING c.staff_id, v_lid, v_luuid;
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'NOT_FOUND: The leave was not found. Refresh and try again.' USING ERRCODE = 'P0001';
  END IF;
  IF v_status IN ('APPROVED', 'REJECTED') THEN
    RAISE EXCEPTION 'LEAVE_DECIDED: The office has already % it. Call the transport office.', lower(v_status) USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('UPDATE %I.tr_staff_leave SET status = ''CANCELLED'' WHERE staff_leave_id = $1', v_sch) USING v_id;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'leave_cancel', transport_core._leave_json(v_sch, v_id));
END $$;

-- ---------------------------------------------------------------------
-- 5. Fuel
-- ---------------------------------------------------------------------
-- A fuel fill: {client_uuid, client_at, vehicle_id, trip_id, fill_date,
-- quantity, rate, amount (quantity x rate when left out), odometer_km,
-- bill_no, fuel_station, payment_mode CASH | CARD | UPI | FUEL_CARD |
-- CREDIT, is_full_tank, bill_photo_url, odometer_photo_url}. Today or up to
-- 30 days back; the reading not below the vehicle's last one less the
-- school's tolerance; a trip only one of theirs on that vehicle. The office
-- checks it (PENDING). -> the entry.
CREATE OR REPLACE FUNCTION transport_core.crew_fuel_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_seen jsonb; v public.tr_vehicle; v_day date; v_qty numeric; v_rate numeric; v_amt numeric;
  v_km numeric; v_pay text; v_trip bigint; v_ok boolean; v_sch text; v_id bigint; v_tol numeric; v_today date := transport_core._today();
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'fuel');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  v := transport_core._crew_vehicle(c.ins, transport_core._crew_num(p_row, 'vehicle_id', 'The vehicle')::bigint);
  v_day := COALESCE(transport_core._crew_day(p_row, 'fill_date'), v_today);
  IF v_day > v_today OR v_day < v_today - 30 THEN
    RAISE EXCEPTION 'BAD_DATE: The fill date can be today or up to 30 days back.' USING ERRCODE = 'P0001';
  END IF;
  v_qty := transport_core._crew_num(p_row, 'quantity', 'The quantity');
  IF v_qty IS NULL OR v_qty <= 0 OR v_qty >= 10000 THEN
    RAISE EXCEPTION 'BAD_QUANTITY: Enter how much was filled.' USING ERRCODE = 'P0001';
  END IF;
  v_rate := transport_core._crew_num(p_row, 'rate', 'The rate');
  IF v_rate IS NOT NULL AND (v_rate <= 0 OR v_rate >= 1000) THEN
    RAISE EXCEPTION 'BAD_RATE: The rate is not right.' USING ERRCODE = 'P0001';
  END IF;
  v_amt := COALESCE(transport_core._crew_num(p_row, 'amount', 'The amount'), round(v_qty * v_rate, 2));
  IF v_amt IS NULL OR v_amt <= 0 OR v_amt >= 10000000 THEN
    RAISE EXCEPTION 'BAD_AMOUNT: Enter the amount paid.' USING ERRCODE = 'P0001';
  END IF;
  v_km := transport_core._crew_num(p_row, 'odometer_km', 'The odometer reading');
  IF v_km IS NOT NULL AND (v_km <= 0 OR v_km >= 10000000) THEN
    RAISE EXCEPTION 'ODOMETER_INVALID: The odometer reading is not valid.' USING ERRCODE = 'P0001';
  END IF;
  SELECT s.odometer_tolerance_km INTO v_tol FROM public.tr_settings s WHERE s.inst_id = c.ins;
  IF v_km IS NOT NULL AND v.odometer_km IS NOT NULL AND v_km < v.odometer_km - COALESCE(v_tol, 5) THEN
    RAISE EXCEPTION 'ODOMETER_BELOW_LAST: % km is below % km, the last reading of %. Check the reading.',
      v_km, v.odometer_km, v.vehicle_code USING ERRCODE = 'P0001';
  END IF;
  v_pay := upper(transport_core._crew_text(p_row, 'payment_mode', 12));
  IF v_pay IS NOT NULL AND v_pay NOT IN ('CASH', 'CARD', 'UPI', 'FUEL_CARD', 'CREDIT') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  v_sch := transport_core._crew_year_of(c.ins, v_day);
  v_trip := transport_core._crew_num(p_row, 'trip_id', 'The trip')::bigint;
  IF v_trip IS NOT NULL THEN
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %1$I.tr_trip t JOIN %1$I.tr_trip_staff m ON m.trip_id = t.trip_id AND m.staff_id = $2
                                    WHERE t.trip_id = $1 AND t.vehicle_id = $3)', v_sch) INTO v_ok USING v_trip, c.staff_id, v.vehicle_id;
    IF NOT v_ok THEN
      RAISE EXCEPTION 'NOT_ON_TRIP: That trip is not one of yours on %.', v.vehicle_code USING ERRCODE = 'P0001';
    END IF;
  END IF;
  EXECUTE format('INSERT INTO %I.tr_fuel_log (inst_id, vehicle_id, fill_date, quantity, rate, amount, odometer_km, bill_no,
                    filled_by_staff_id, trip_id, fuel_station, payment_mode, is_full_tank, bill_photo_url, odometer_photo_url,
                    verify_status, client_uuid, client_at)
                  VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, ''PENDING'', $16, $17)
                  RETURNING fuel_log_id', v_sch)
     INTO v_id USING c.ins, v.vehicle_id, v_day, v_qty, v_rate, v_amt, v_km, transport_core._crew_text(p_row, 'bill_no', 40),
          c.staff_id, v_trip, transport_core._crew_text(p_row, 'fuel_station', 120), v_pay,
          transport_core._crew_bool(p_row, 'is_full_tank', true), transport_core._crew_photo(p_row->>'bill_photo_url', c.ins),
          transport_core._crew_photo(p_row->>'odometer_photo_url', c.ins), v_uuid, transport_core._crew_raw_at(p_row);
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'fuel', transport_core._fuel_json(v_sch, v_id));
END $$;

-- ---------------------------------------------------------------------
-- 6. Vehicle service
-- ---------------------------------------------------------------------
-- A problem or a service: {client_uuid, client_at, kind REPORT | RECORD,
-- vehicle_id, service_type PERIODIC | REPAIR | TYRE | BATTERY | ACCIDENT |
-- OTHER, description, photo_url, and for a RECORD (a service done)
-- service_date, odometer_km, workshop, amount, next_due_date, next_due_km,
-- downtime_days, bill_no, bill_photo_url}. A REPORT is today's and needs
-- what is wrong; a RECORD is COMPLETED, done today or up to 60 days back.
-- The office checks it (PENDING). -> the record.
CREATE OR REPLACE FUNCTION transport_core.crew_service_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_seen jsonb; v public.tr_vehicle; v_kind text; v_type text; v_day date; v_desc text;
  v_next date; v_down numeric; v_km numeric; v_amt numeric; v_due_km numeric; v_id bigint; v_today date := transport_core._today();
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'service');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  v := transport_core._crew_vehicle(c.ins, transport_core._crew_num(p_row, 'vehicle_id', 'The vehicle')::bigint);
  v_kind := upper(COALESCE(transport_core._crew_text(p_row, 'kind', 10), ''));
  IF v_kind NOT IN ('REPORT', 'RECORD') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  v_type := upper(COALESCE(transport_core._crew_text(p_row, 'service_type', 15), CASE WHEN v_kind = 'REPORT' THEN 'REPAIR' END, ''));
  IF v_type NOT IN ('PERIODIC', 'REPAIR', 'TYRE', 'BATTERY', 'ACCIDENT', 'OTHER') THEN
    RAISE EXCEPTION 'TYPE_REQUIRED: Choose the kind of service.' USING ERRCODE = 'P0001';
  END IF;
  v_desc := transport_core._crew_text(p_row, 'description', 1000);
  v_km := transport_core._crew_num(p_row, 'odometer_km', 'The odometer reading');
  IF v_km IS NOT NULL AND (v_km <= 0 OR v_km >= 10000000) THEN
    RAISE EXCEPTION 'ODOMETER_INVALID: The odometer reading is not valid.' USING ERRCODE = 'P0001';
  END IF;
  IF v_kind = 'REPORT' THEN
    IF v_desc IS NULL THEN
      RAISE EXCEPTION 'DESCRIPTION_REQUIRED: Write what is wrong.' USING ERRCODE = 'P0001';
    END IF;
    v_day := (transport_core._crew_client_at(p_row) AT TIME ZONE 'Asia/Kolkata')::date;
  ELSE
    v_day := transport_core._crew_day(p_row, 'service_date');
    IF v_day IS NULL OR v_day > v_today OR v_day < v_today - 60 THEN
      RAISE EXCEPTION 'BAD_DATE: The service date can be today or up to 60 days back.' USING ERRCODE = 'P0001';
    END IF;
    v_next := transport_core._crew_day(p_row, 'next_due_date');
    IF v_next IS NOT NULL AND v_next <= v_day THEN
      RAISE EXCEPTION 'BAD_DATE: The next service is due after this one.' USING ERRCODE = 'P0001';
    END IF;
    v_down := transport_core._crew_num(p_row, 'downtime_days', 'The days off the road');
    IF v_down IS NOT NULL AND (v_down < 0 OR v_down > 365) THEN
      RAISE EXCEPTION 'BAD_NUMBER: The days off the road are not right.' USING ERRCODE = 'P0001';
    END IF;
    v_amt := transport_core._crew_num(p_row, 'amount', 'The amount');
    IF v_amt IS NOT NULL AND (v_amt < 0 OR v_amt >= 10000000) THEN
      RAISE EXCEPTION 'BAD_AMOUNT: The amount is not right.' USING ERRCODE = 'P0001';
    END IF;
    v_due_km := transport_core._crew_num(p_row, 'next_due_km', 'The next service km');
    IF v_due_km IS NOT NULL AND v_km IS NOT NULL AND v_due_km <= v_km THEN
      RAISE EXCEPTION 'BAD_NUMBER: The next service km is after this reading.' USING ERRCODE = 'P0001';
    END IF;
  END IF;
  INSERT INTO public.tr_vehicle_service (inst_id, vehicle_id, service_type, service_date, odometer_km, workshop, description, amount,
                                         next_due_date, next_due_km, downtime_days, acad_year_id, status, completed_on, bill_no,
                                         bill_photo_url, photo_url, reported_by_staff_id, verify_status, client_uuid, client_at)
  VALUES (c.ins, v.vehicle_id, v_type, v_day, v_km, transport_core._crew_text(p_row, 'workshop', 120), v_desc, v_amt,
          v_next, v_due_km, v_down::smallint, transport_core._crew_iyr(c.ins, v_day),
          CASE v_kind WHEN 'REPORT' THEN 'REPORTED' ELSE 'COMPLETED' END, CASE WHEN v_kind = 'RECORD' THEN v_day END,
          transport_core._crew_text(p_row, 'bill_no', 40), transport_core._crew_photo(p_row->>'bill_photo_url', c.ins),
          transport_core._crew_photo(p_row->>'photo_url', c.ins), c.staff_id, 'PENDING', v_uuid, transport_core._crew_raw_at(p_row))
  RETURNING service_id INTO v_id;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'service', transport_core._service_json(v_id));
END $$;

-- A problem they reported, followed up: {client_uuid, client_at, service_id
-- or service_uuid, status IN_WORKSHOP (from REPORTED) | COMPLETED |
-- CANCELLED, expected_ready_date, completed_on, workshop, amount, bill_no,
-- bill_photo_url, odometer_km, next_due_date, next_due_km, downtime_days,
-- description}. Not once it is completed or cancelled. The office checks
-- it again (PENDING). -> the record.
CREATE OR REPLACE FUNCTION transport_core.crew_service_update(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_seen jsonb; s public.tr_vehicle_service; v_sid bigint; v_suuid uuid; v_to text;
  v_done date; v_ready date; v_today date := transport_core._today();
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'service_update');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  BEGIN
    v_sid := NULLIF(p_row->>'service_id', '')::bigint;
    v_suuid := NULLIF(p_row->>'service_uuid', '')::uuid;
  EXCEPTION WHEN OTHERS THEN v_sid := NULL; v_suuid := NULL;
  END;
  SELECT * INTO s FROM public.tr_vehicle_service x
   WHERE x.inst_id = c.ins AND x.reported_by_staff_id = c.staff_id AND (x.service_id = v_sid OR x.client_uuid = v_suuid)
   ORDER BY x.service_id = v_sid DESC NULLS LAST LIMIT 1 FOR UPDATE;
  IF s.service_id IS NULL THEN
    RAISE EXCEPTION 'NOT_FOUND: The record was not found. Refresh and try again.' USING ERRCODE = 'P0001';
  END IF;
  IF s.status IN ('COMPLETED', 'CANCELLED') THEN
    RAISE EXCEPTION 'SERVICE_CLOSED: This record is already %.', lower(s.status) USING ERRCODE = 'P0001';
  END IF;
  v_to := upper(COALESCE(transport_core._crew_text(p_row, 'status', 12), ''));
  IF v_to NOT IN ('IN_WORKSHOP', 'COMPLETED', 'CANCELLED') OR (v_to = 'IN_WORKSHOP' AND s.status <> 'REPORTED') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  v_ready := transport_core._crew_day(p_row, 'expected_ready_date');
  v_done := CASE WHEN v_to = 'COMPLETED' THEN COALESCE(transport_core._crew_day(p_row, 'completed_on'), v_today) END;
  IF v_done IS NOT NULL AND (v_done > v_today OR v_done < s.service_date) THEN
    RAISE EXCEPTION 'BAD_DATE: It was done between % and today.', to_char(s.service_date, 'DD-MM-YYYY') USING ERRCODE = 'P0001';
  END IF;
  UPDATE public.tr_vehicle_service SET status = v_to,
         expected_ready_date = COALESCE(v_ready, expected_ready_date),
         completed_on = v_done,
         workshop = COALESCE(transport_core._crew_text(p_row, 'workshop', 120), workshop),
         amount = COALESCE(transport_core._crew_num(p_row, 'amount', 'The amount'), amount),
         bill_no = COALESCE(transport_core._crew_text(p_row, 'bill_no', 40), bill_no),
         bill_photo_url = COALESCE(transport_core._crew_photo(p_row->>'bill_photo_url', c.ins), bill_photo_url),
         odometer_km = COALESCE(transport_core._crew_num(p_row, 'odometer_km', 'The odometer reading'), odometer_km),
         next_due_date = COALESCE(transport_core._crew_day(p_row, 'next_due_date'), next_due_date),
         next_due_km = COALESCE(transport_core._crew_num(p_row, 'next_due_km', 'The next service km'), next_due_km),
         downtime_days = COALESCE(transport_core._crew_num(p_row, 'downtime_days', 'The days off the road')::smallint, downtime_days),
         description = COALESCE(transport_core._crew_text(p_row, 'description', 1000), description),
         verify_status = 'PENDING', verified_by = NULL, verified_at = NULL
   WHERE service_id = s.service_id;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'service_update', transport_core._service_json(s.service_id));
END $$;

-- ---------------------------------------------------------------------
-- 7. Alternate vehicle
-- ---------------------------------------------------------------------
-- Ask for an alternate vehicle: {client_uuid, client_at,
-- original_vehicle_id, from_date, to_date, schedule_ids (none: all of the
-- vehicle's), reason_code SERVICE | BREAKDOWN | ACCIDENT | DOC_EXPIRED |
-- NO_DRIVER | OTHER (needs remarks), service_id, remarks}. From today to
-- 60 days ahead, 31 days at most, in one academic year, not over another
-- open request for the vehicle. The office approves it with the vehicle.
-- -> the request (REQUESTED).
CREATE OR REPLACE FUNCTION transport_core.crew_vehicle_change_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_seen jsonb; v public.tr_vehicle; v_from date; v_to date; v_reason text; v_rem text;
  v_sch text; v_ids bigint[]; v_bad bigint; v_other text; v_svc bigint; v_id bigint; v_today date := transport_core._today();
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'vehicle_change');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  v := transport_core._crew_vehicle(c.ins, transport_core._crew_num(p_row, 'original_vehicle_id', 'The vehicle')::bigint);
  v_from := transport_core._crew_day(p_row, 'from_date');
  v_to := COALESCE(transport_core._crew_day(p_row, 'to_date'), v_from);
  IF v_from IS NULL THEN
    RAISE EXCEPTION 'DATES_REQUIRED: Choose the days.' USING ERRCODE = 'P0001';
  END IF;
  IF v_to < v_from THEN
    RAISE EXCEPTION 'BAD_DATES: The last day is before the first.' USING ERRCODE = 'P0001';
  END IF;
  IF v_from < v_today OR v_from > v_today + 60 OR v_to - v_from > 30 THEN
    RAISE EXCEPTION 'BAD_DATES: From today up to 60 days ahead, for at most 31 days.' USING ERRCODE = 'P0001';
  END IF;
  v_reason := upper(COALESCE(transport_core._crew_text(p_row, 'reason_code', 20), ''));
  IF v_reason NOT IN ('SERVICE', 'BREAKDOWN', 'ACCIDENT', 'DOC_EXPIRED', 'NO_DRIVER', 'OTHER') THEN
    RAISE EXCEPTION 'REASON_REQUIRED: Choose why.' USING ERRCODE = 'P0001';
  END IF;
  v_rem := transport_core._crew_text(p_row, 'remarks', 500);
  IF v_reason = 'OTHER' AND v_rem IS NULL THEN
    RAISE EXCEPTION 'REMARKS_REQUIRED: Write why.' USING ERRCODE = 'P0001';
  END IF;
  v_sch := transport_core._crew_year_of(c.ins, v_from);
  IF transport_core._crew_year_of(c.ins, v_to) <> v_sch THEN
    RAISE EXCEPTION 'BAD_DATES: The academic year ends in between. Ask for each year separately.' USING ERRCODE = 'P0001';
  END IF;
  -- the schedules: the vehicle's own (none: all of them)
  IF jsonb_typeof(p_row->'schedule_ids') = 'array' AND jsonb_array_length(p_row->'schedule_ids') > 0 THEN
    BEGIN
      SELECT array_agg(DISTINCT x::bigint) INTO v_ids FROM jsonb_array_elements_text(p_row->'schedule_ids') x;
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
    END;
    EXECUTE format('SELECT x FROM unnest($1) x WHERE NOT EXISTS (SELECT 1 FROM %I.tr_trip_schedule s
                     WHERE s.schedule_id = x AND s.vehicle_id = $2 AND s.inst_id = $3) LIMIT 1', v_sch)
       INTO v_bad USING v_ids, v.vehicle_id, c.ins;
    IF v_bad IS NOT NULL THEN
      RAISE EXCEPTION 'SCHEDULE_NOT_OF_VEHICLE: A trip chosen is not run by %. Refresh and try again.', v.vehicle_code USING ERRCODE = 'P0001';
    END IF;
  END IF;
  v_svc := transport_core._crew_num(p_row, 'service_id', 'The service record')::bigint;
  IF v_svc IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tr_vehicle_service s WHERE s.service_id = v_svc AND s.vehicle_id = v.vehicle_id) THEN
    v_svc := NULL;
  END IF;
  EXECUTE format('SELECT to_char(r.from_date, ''DD-MM-YYYY'') FROM %I.tr_vehicle_change_request r
                   WHERE r.original_vehicle_id = $1 AND r.status IN (''REQUESTED'', ''APPROVED'') AND r.from_date <= $3 AND r.to_date >= $2
                   LIMIT 1', v_sch) INTO v_other USING v.vehicle_id, v_from, v_to;
  IF v_other IS NOT NULL THEN
    RAISE EXCEPTION 'VCR_OVERLAP: A request for % from % is already open.', v.vehicle_code, v_other USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('INSERT INTO %I.tr_vehicle_change_request (inst_id, original_vehicle_id, from_date, to_date, schedule_ids, reason_code,
                    service_id, remarks, requested_by_staff_id, client_uuid, client_at)
                  VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) RETURNING change_id', v_sch)
     INTO v_id USING c.ins, v.vehicle_id, v_from, v_to, v_ids, v_reason, v_svc, v_rem, c.staff_id, v_uuid, transport_core._crew_raw_at(p_row);
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'vehicle_change', transport_core._vcr_json(v_sch, v_id));
END $$;

-- Withdraw a request the office has not decided on: {client_uuid, from_date
-- (its year), change_id or change_uuid}. -> the request (CANCELLED).
CREATE OR REPLACE FUNCTION transport_core.crew_vehicle_change_cancel(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_seen jsonb; v_sch text; v_id bigint; v_cid bigint; v_cuuid uuid; v_status text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'vehicle_change_cancel');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  v_sch := transport_core._crew_year_of(c.ins, COALESCE(transport_core._crew_day(p_row, 'from_date'), transport_core._today()));
  BEGIN
    v_cid := NULLIF(p_row->>'change_id', '')::bigint;
    v_cuuid := NULLIF(p_row->>'change_uuid', '')::uuid;
  EXCEPTION WHEN OTHERS THEN v_cid := NULL; v_cuuid := NULL;
  END;
  EXECUTE format('SELECT r.change_id, r.status FROM %I.tr_vehicle_change_request r
                   WHERE r.requested_by_staff_id = $1 AND (r.change_id = $2 OR r.client_uuid = $3) FOR UPDATE', v_sch)
     INTO v_id, v_status USING c.staff_id, v_cid, v_cuuid;
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'NOT_FOUND: The request was not found. Refresh and try again.' USING ERRCODE = 'P0001';
  END IF;
  IF v_status IN ('APPROVED', 'REJECTED', 'CLOSED') THEN
    RAISE EXCEPTION 'REQUEST_DECIDED: The office has already % it. Call the transport office.',
      CASE v_status WHEN 'CLOSED' THEN 'closed' ELSE lower(v_status) END USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('UPDATE %I.tr_vehicle_change_request SET status = ''CANCELLED'' WHERE change_id = $1', v_sch) USING v_id;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'vehicle_change_cancel', transport_core._vcr_json(v_sch, v_id));
END $$;

-- ---------------------------------------------------------------------
-- 8. What the app lists
-- ---------------------------------------------------------------------
-- The crew member's requests and what they need to make them:
-- {today, leaves, fuel (60 days), services (theirs, 120 days and those
-- still open), vehicle_changes, vehicles: [{vehicle_id, vehicle_code,
-- registration_no, status, odometer_km, mine (a bus of their duty or of
-- their trips of the last 30 days)}], schedules: [{schedule_id,
-- schedule_code, schedule_name, direction, planned_start, vehicle_id}]
-- (of their buses)}. Leave and vehicle changes of this academic year and
-- the next one when it is set up.
CREATE OR REPLACE FUNCTION transport_core.crew_requests(p_token text)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_today date := transport_core._today(); v_years text[]; s text; v_leaves jsonb := '[]'; v_vcr jsonb := '[]';
  v_fuel jsonb := '[]'; v_mine bigint[] := '{}'; v_more bigint[]; v_sch text; v_vehicles jsonb; v_sched jsonb := '[]'; v_part jsonb;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_years := transport_core._crew_years(c.ins);
  FOREACH s IN ARRAY v_years LOOP
    EXECUTE format('SELECT COALESCE(jsonb_agg(transport_core._leave_json(%1$L, l.staff_leave_id) ORDER BY l.from_date DESC), ''[]'')
                      FROM %1$I.tr_staff_leave l WHERE l.staff_id = $1 AND l.to_date >= $2', s)
       INTO v_part USING c.staff_id, v_today - 120;
    v_leaves := v_leaves || v_part;
    EXECUTE format('SELECT COALESCE(jsonb_agg(transport_core._vcr_json(%1$L, r.change_id) ORDER BY r.from_date DESC), ''[]'')
                      FROM %1$I.tr_vehicle_change_request r WHERE r.requested_by_staff_id = $1 AND r.to_date >= $2', s)
       INTO v_part USING c.staff_id, v_today - 120;
    v_vcr := v_vcr || v_part;
    -- their buses: of their duty, and of their trips of the last 30 days
    EXECUTE format('SELECT array_agg(DISTINCT x) FROM (
                      SELECT s.vehicle_id AS x FROM %1$I.tr_duty_assignment d JOIN %1$I.tr_trip_schedule s ON s.schedule_id = d.schedule_id
                       WHERE d.staff_id = $1 AND s.is_active AND (d.effective_to IS NULL OR d.effective_to >= $2)
                      UNION
                      SELECT t.vehicle_id FROM %1$I.tr_trip t JOIN %1$I.tr_trip_staff m ON m.trip_id = t.trip_id AND m.staff_id = $1
                       WHERE t.trip_date BETWEEN $2 - 30 AND $2) q', s)
       INTO v_more USING c.staff_id, v_today;
    v_mine := v_mine || COALESCE(v_more, '{}');
  END LOOP;
  BEGIN
    v_sch := transport_core._date_year(c.ins::integer, v_today);
  EXCEPTION WHEN OTHERS THEN v_sch := NULL;
  END;
  IF v_sch IS NOT NULL THEN
    EXECUTE format('SELECT COALESCE(jsonb_agg(transport_core._fuel_json(%1$L, f.fuel_log_id) ORDER BY f.fill_date DESC, f.fuel_log_id DESC), ''[]'')
                      FROM %1$I.tr_fuel_log f WHERE f.filled_by_staff_id = $1 AND f.fill_date >= $2', v_sch)
       INTO v_fuel USING c.staff_id, v_today - 60;
    EXECUTE format('SELECT COALESCE(jsonb_agg(jsonb_build_object(''schedule_id'', s.schedule_id, ''schedule_code'', s.schedule_code,
                      ''schedule_name'', s.schedule_name, ''direction'', s.direction, ''planned_start'', to_char(s.planned_start, ''HH24:MI''),
                      ''vehicle_id'', s.vehicle_id) ORDER BY s.planned_start, s.schedule_code), ''[]'')
                      FROM %I.tr_trip_schedule s WHERE s.inst_id = $1 AND s.is_active AND s.vehicle_id = ANY ($2)', v_sch)
       INTO v_sched USING c.ins, v_mine;
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('vehicle_id', v.vehicle_id, 'vehicle_code', v.vehicle_code,
           'registration_no', v.registration_no, 'status', v.status, 'odometer_km', v.odometer_km, 'mine', v.vehicle_id = ANY (v_mine))
           ORDER BY (v.vehicle_id = ANY (v_mine)) DESC, v.vehicle_code), '[]')
    INTO v_vehicles FROM public.tr_vehicle v WHERE v.inst_id = c.ins AND v.status IN ('ACTIVE', 'UNDER_REPAIR');
  RETURN jsonb_build_object('today', v_today, 'server_time', now(),
    'leaves', v_leaves, 'vehicle_changes', v_vcr, 'fuel', v_fuel,
    'services', COALESCE((SELECT jsonb_agg(transport_core._service_json(x.service_id) ORDER BY x.service_date DESC, x.service_id DESC)
                            FROM public.tr_vehicle_service x
                           WHERE x.inst_id = c.ins AND x.reported_by_staff_id = c.staff_id
                             AND (x.service_date >= v_today - 120 OR x.status IN ('REPORTED', 'IN_WORKSHOP'))), '[]'),
    'vehicles', v_vehicles, 'schedules', v_sched);
END $$;

-- The crew member's records of a month ('YYYY-MM', default this one):
-- {month, trips: [{trip_id, trip_date, schedule_code, direction, status,
-- vehicle_code, roles, actual_start_at, actual_end_at, running_km}],
-- trips_done, km (completed trips they drove), km_months: [{month, km,
-- trips}] (the academic year's months so far), expenses: [{approval_status,
-- count, amount}], documents: [{doc_type, doc_no, expiry_date, days_left}]
-- (their current documents and licence)}.
CREATE OR REPLACE FUNCTION transport_core.crew_history(p_token text, p_month text)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_today date := transport_core._today(); v_first date; v_last date; v_sch text;
  v_trips jsonb := '[]'; v_months jsonb := '[]'; v_exp jsonb := '[]'; v_docs jsonb;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  BEGIN
    v_first := to_date(COALESCE(NULLIF(btrim(p_month), ''), to_char(v_today, 'YYYY-MM')) || '-01', 'YYYY-MM-DD');
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'BAD_DATE: The month is not valid.' USING ERRCODE = 'P0001';
  END;
  v_last := (v_first + interval '1 month')::date - 1;
  BEGIN
    v_sch := transport_core._date_year(c.ins::integer, LEAST(v_last, GREATEST(v_first, v_today)));
  EXCEPTION WHEN OTHERS THEN
    BEGIN
      v_sch := transport_core._date_year(c.ins::integer, v_first);
    EXCEPTION WHEN OTHERS THEN v_sch := NULL;
    END;
  END;
  IF v_sch IS NOT NULL THEN
    EXECUTE format($q$
      SELECT COALESCE(jsonb_agg(jsonb_build_object('trip_id', t.trip_id, 'trip_date', t.trip_date, 'schedule_code', s.schedule_code,
               'direction', t.direction, 'status', t.status, 'vehicle_code', v.vehicle_code,
               'roles', (SELECT jsonb_agg(DISTINCT m.duty_role) FROM %1$I.tr_trip_staff m WHERE m.trip_id = t.trip_id AND m.staff_id = $1),
               'actual_start_at', t.actual_start_at, 'actual_end_at', t.actual_end_at, 'running_km', t.running_km)
               ORDER BY t.trip_date DESC, t.planned_start_at DESC), '[]')
        FROM %1$I.tr_trip t JOIN %1$I.tr_trip_schedule s ON s.schedule_id = t.schedule_id
        JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id
       WHERE t.inst_id = $2 AND t.trip_date BETWEEN $3 AND $4
         AND EXISTS (SELECT 1 FROM %1$I.tr_trip_staff m WHERE m.trip_id = t.trip_id AND m.staff_id = $1) $q$, v_sch)
      INTO v_trips USING c.staff_id, c.ins, v_first, v_last;
    EXECUTE format($q$
      SELECT COALESCE(jsonb_agg(jsonb_build_object('month', q.m, 'km', q.km, 'trips', q.n) ORDER BY q.m DESC), '[]') FROM (
        SELECT to_char(t.trip_date, 'YYYY-MM') AS m, COALESCE(sum(t.running_km), 0) AS km, count(*) AS n
          FROM %1$I.tr_trip t JOIN %1$I.tr_trip_staff m ON m.trip_id = t.trip_id AND m.staff_id = $1 AND m.duty_role = 'DRIVER'
         WHERE t.inst_id = $2 AND t.status = 'COMPLETED' AND t.trip_date <= $3
         GROUP BY 1) q $q$, v_sch)
      INTO v_months USING c.staff_id, c.ins, v_last;
    IF to_regclass(format('%I.tr_trip_expense', v_sch)) IS NOT NULL THEN
      EXECUTE format('SELECT COALESCE(jsonb_agg(jsonb_build_object(''approval_status'', q.a, ''count'', q.n, ''amount'', q.amt) ORDER BY q.a), ''[]'')
                        FROM (SELECT e.approval_status AS a, count(*) AS n, sum(e.amount) AS amt FROM %I.tr_trip_expense e
                               WHERE e.entered_by_staff_id = $1 AND e.expense_date BETWEEN $2 AND $3 GROUP BY 1) q', v_sch)
        INTO v_exp USING c.staff_id, v_first, v_last;
    END IF;
  END IF;
  -- their documents: the current ones with an expiry date, and the licence on their record
  SELECT COALESCE(jsonb_agg(jsonb_build_object('doc_type', q.t, 'doc_no', q.n, 'expiry_date', q.e, 'days_left', q.e - v_today)
           ORDER BY q.e), '[]')
    INTO v_docs FROM (
      SELECT d.doc_type AS t, d.doc_no AS n, d.expiry_date AS e FROM public.tr_staff_document d
       WHERE d.staff_id = c.staff_id AND d.is_current AND d.expiry_date IS NOT NULL
      UNION ALL
      SELECT 'DRIVING_LICENCE', f.license_number, f.license_valid_till FROM public.tr_staff f
       WHERE f.staff_id = c.staff_id AND f.license_valid_till IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM public.tr_staff_document d WHERE d.staff_id = f.staff_id AND d.is_current
                           AND d.doc_type = 'DRIVING_LICENCE' AND d.expiry_date IS NOT NULL)) q;
  RETURN jsonb_build_object('month', to_char(v_first, 'YYYY-MM'), 'trips', v_trips,
    'trips_done', (SELECT count(*) FROM jsonb_array_elements(v_trips) x WHERE x->>'status' = 'COMPLETED'),
    'km', COALESCE((SELECT sum((x->>'running_km')::numeric) FROM jsonb_array_elements(v_trips) x
                     WHERE x->>'status' = 'COMPLETED' AND x->'roles' ? 'DRIVER'), 0),
    'km_months', v_months, 'expenses', v_exp, 'documents', v_docs);
END $$;

-- ---------------------------------------------------------------------
-- 9. Desktop: Crew Requests
-- ---------------------------------------------------------------------
-- The requests of one kind for the office: {kind LEAVE | EXPENSE | FUEL |
-- SERVICE | VEHICLE_CHANGE | EXTRA_RIDER, status PENDING (waiting, the
-- default) | ALL (the last 60 days)}. Each row has its id and day (the
-- key and the year for tr_crew_request_decide), the crew member and what
-- they asked for; a vehicle change also the vehicles that can run it.
-- -> {kind, rows, counts: {LEAVE: n waiting, ...}}.
CREATE OR REPLACE FUNCTION transport_core.crew_requests_admin(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_kind text; v_all boolean; v_today date := transport_core._today(); v_since date; v_years text[]; s text;
  v_rows jsonb := '[]'; v_part jsonb; v_counts jsonb; n_leave bigint := 0; n_exp bigint := 0; n_fuel bigint := 0; n_vcr bigint := 0;
  n_rider bigint := 0; v_n bigint; v_app text; v_stu text;
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Crew Requests']);
  v_kind := upper(COALESCE(NULLIF(btrim(p_row->>'kind'), ''), 'LEAVE'));
  IF v_kind NOT IN ('LEAVE', 'EXPENSE', 'FUEL', 'SERVICE', 'VEHICLE_CHANGE', 'EXTRA_RIDER') THEN
    RAISE EXCEPTION 'Choose what to list.';
  END IF;
  v_all := upper(COALESCE(p_row->>'status', 'PENDING')) = 'ALL';
  v_since := v_today - 60;
  v_years := transport_core._crew_years(c.ins);

  FOREACH s IN ARRAY v_years LOOP
    -- how many wait, of each kind
    EXECUTE format('SELECT count(*) FROM %I.tr_staff_leave WHERE inst_id = $1 AND status = ''APPLIED''', s) INTO v_n USING c.ins;
    n_leave := n_leave + v_n;
    EXECUTE format('SELECT count(*) FROM %I.tr_vehicle_change_request WHERE inst_id = $1 AND status = ''REQUESTED''', s) INTO v_n USING c.ins;
    n_vcr := n_vcr + v_n;
    IF to_regclass(format('%I.tr_trip_expense', s)) IS NOT NULL THEN
      EXECUTE format('SELECT count(*) FROM %I.tr_trip_expense WHERE inst_id = $1 AND approval_status = ''PENDING''', s) INTO v_n USING c.ins;
      n_exp := n_exp + v_n;
    END IF;
    EXECUTE format('SELECT count(*) FROM %I.tr_fuel_log WHERE inst_id = $1 AND verify_status = ''PENDING''', s) INTO v_n USING c.ins;
    n_fuel := n_fuel + v_n;
    EXECUTE format('SELECT count(*) FROM %1$I.tr_trip_student x JOIN %1$I.tr_trip t ON t.trip_id = x.trip_id
                     WHERE t.inst_id = $1 AND x.approval_status = ''PENDING''', s) INTO v_n USING c.ins;
    n_rider := n_rider + v_n;

    IF v_kind = 'LEAVE' THEN
      EXECUTE format($q$
        SELECT COALESCE(jsonb_agg(transport_core._leave_json(%1$L, l.staff_leave_id) || jsonb_build_object(
                 'id', l.staff_leave_id, 'day', l.from_date, 'staff_id', l.staff_id, 'staff_name', f.full_name, 'staff_code', f.staff_code,
                 'staff_type', f.staff_type, 'mobile', f.mobile, 'decided_by_name', transport_core._user_name(l.decided_by),
                 'by_app', l.applied_by_staff_id IS NOT NULL)
                 ORDER BY l.status <> 'APPLIED', l.from_date DESC), '[]')
          FROM %1$I.tr_staff_leave l JOIN public.tr_staff f ON f.staff_id = l.staff_id
         WHERE l.inst_id = $1 AND (l.status = 'APPLIED' OR ($2 AND l.to_date >= $3)) $q$, s)
        INTO v_part USING c.ins, v_all, v_since;
      v_rows := v_rows || v_part;
    ELSIF v_kind = 'EXPENSE' AND to_regclass(format('%I.tr_trip_expense', s)) IS NOT NULL THEN
      EXECUTE format($q$
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', e.expense_id, 'day', e.expense_date, 'expense_date', e.expense_date,
                 'expense_type', e.expense_type, 'amount', e.amount, 'payment_mode', e.payment_mode, 'bill_no', e.bill_no,
                 'bill_photo_url', e.bill_photo_url, 'remarks', e.remarks, 'vehicle_code', v.vehicle_code,
                 'schedule_code', (SELECT sc.schedule_code FROM %1$I.tr_trip t JOIN %1$I.tr_trip_schedule sc ON sc.schedule_id = t.schedule_id
                                    WHERE t.trip_id = e.trip_id),
                 'staff_name', f.full_name, 'staff_code', f.staff_code, 'status', e.approval_status,
                 'decision_remarks', e.approver_remarks, 'decided_at', e.approved_at, 'decided_by_name', transport_core._user_name(e.approved_by))
                 ORDER BY e.approval_status <> 'PENDING', e.expense_date DESC, e.expense_id DESC), '[]')
          FROM %1$I.tr_trip_expense e JOIN public.tr_vehicle v ON v.vehicle_id = e.vehicle_id
          JOIN public.tr_staff f ON f.staff_id = e.entered_by_staff_id
         WHERE e.inst_id = $1 AND (e.approval_status = 'PENDING' OR ($2 AND e.expense_date >= $3)) $q$, s)
        INTO v_part USING c.ins, v_all, v_since;
      v_rows := v_rows || v_part;
    ELSIF v_kind = 'FUEL' THEN
      EXECUTE format($q$
        SELECT COALESCE(jsonb_agg(transport_core._fuel_json(%1$L, f.fuel_log_id) || jsonb_build_object(
                 'id', f.fuel_log_id, 'day', f.fill_date, 'bill_photo_url', f.bill_photo_url, 'odometer_photo_url', f.odometer_photo_url,
                 'staff_name', st.full_name, 'staff_code', st.staff_code, 'status', f.verify_status,
                 'decision_remarks', f.verify_remarks, 'decided_at', f.verified_at, 'decided_by_name', transport_core._user_name(f.verified_by))
                 ORDER BY f.verify_status <> 'PENDING', f.fill_date DESC, f.fuel_log_id DESC), '[]')
          FROM %1$I.tr_fuel_log f LEFT JOIN public.tr_staff st ON st.staff_id = f.filled_by_staff_id
         WHERE f.inst_id = $1 AND (f.verify_status = 'PENDING' OR ($2 AND f.fill_date >= $3 AND f.client_uuid IS NOT NULL)) $q$, s)
        INTO v_part USING c.ins, v_all, v_since;
      v_rows := v_rows || v_part;
    ELSIF v_kind = 'VEHICLE_CHANGE' THEN
      EXECUTE format($q$
        SELECT COALESCE(jsonb_agg(transport_core._vcr_json(%1$L, r.change_id) || jsonb_build_object(
                 'id', r.change_id, 'day', r.from_date, 'staff_name', f.full_name, 'staff_code', f.staff_code,
                 'service', (SELECT jsonb_build_object('service_type', x.service_type, 'status', x.status, 'description', x.description)
                               FROM public.tr_vehicle_service x WHERE x.service_id = r.service_id),
                 'decided_by_name', transport_core._user_name(r.decided_by))
                 ORDER BY r.status <> 'REQUESTED', r.from_date DESC), '[]')
          FROM %1$I.tr_vehicle_change_request r LEFT JOIN public.tr_staff f ON f.staff_id = r.requested_by_staff_id
         WHERE r.inst_id = $1 AND (r.status = 'REQUESTED' OR ($2 AND r.to_date >= $3)) $q$, s)
        INTO v_part USING c.ins, v_all, v_since;
      v_rows := v_rows || v_part;
    ELSIF v_kind = 'EXTRA_RIDER' THEN
      v_app := transport_core._crew_app_year(c.ins, s);
      v_stu := CASE WHEN v_app IS NOT NULL AND to_regclass(format('%I.students', v_app)) IS NOT NULL THEN format('%I.students', v_app)
                    ELSE '(SELECT NULL::bigint AS stu_id, NULL::text AS stuadmno, NULL::text AS stuname, NULL::text AS stuclass)' END;
      EXECUTE format($q$
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', x.trip_student_id, 'day', t.trip_date, 'trip_date', t.trip_date,
                 'schedule_code', sc.schedule_code, 'direction', t.direction, 'vehicle_code', v.vehicle_code,
                 'stuadmno', su.stuadmno, 'stuname', COALESCE(su.stuname, 'Student ' || x.student_id), 'stuclass', su.stuclass,
                 'rider_type', x.rider_type, 'extra_reason', x.extra_reason, 'extra_remarks', x.extra_remarks, 'rider_status', x.status,
                 'status', x.approval_status, 'decision_remarks', x.approval_remarks, 'decided_at', x.approved_at,
                 'decided_by_name', transport_core._user_name(x.approved_by))
                 ORDER BY x.approval_status <> 'PENDING', t.trip_date DESC, sc.schedule_code), '[]')
          FROM %1$I.tr_trip_student x JOIN %1$I.tr_trip t ON t.trip_id = x.trip_id
          JOIN %1$I.tr_trip_schedule sc ON sc.schedule_id = t.schedule_id JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id
          LEFT JOIN %2$s su ON su.stu_id = x.student_id
         WHERE t.inst_id = $1 AND x.approval_status <> 'NA' AND (x.approval_status = 'PENDING' OR ($2 AND t.trip_date >= $3)) $q$, s, v_stu)
        INTO v_part USING c.ins, v_all, v_since;
      v_rows := v_rows || v_part;
    END IF;
  END LOOP;

  -- service records are in public, with their year
  SELECT count(*) INTO v_n FROM public.tr_vehicle_service x WHERE x.inst_id = c.ins AND x.verify_status = 'PENDING';
  IF v_kind = 'SERVICE' THEN
    SELECT COALESCE(jsonb_agg(transport_core._service_json(x.service_id) || jsonb_build_object(
             'id', x.service_id, 'day', x.service_date, 'bill_photo_url', x.bill_photo_url, 'photo_url', x.photo_url,
             'staff_name', f.full_name, 'staff_code', f.staff_code, 'decision_remarks', x.verify_remarks, 'decided_at', x.verified_at,
             'decided_by_name', transport_core._user_name(x.verified_by), 'service_status', x.status, 'status', x.verify_status)
             ORDER BY x.verify_status <> 'PENDING', x.service_date DESC, x.service_id DESC), '[]')
      INTO v_rows
      FROM public.tr_vehicle_service x LEFT JOIN public.tr_staff f ON f.staff_id = x.reported_by_staff_id
     WHERE x.inst_id = c.ins AND (x.verify_status = 'PENDING' OR (v_all AND x.service_date >= v_since AND x.reported_by_staff_id IS NOT NULL));
  END IF;

  -- a vehicle change: the vehicles that can run it
  IF v_kind = 'VEHICLE_CHANGE' THEN
    v_rows := jsonb_build_object('rows', v_rows, 'vehicles', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('vehicle_id', v.vehicle_id, 'vehicle_code', v.vehicle_code, 'registration_no', v.registration_no,
               'capacity', v.seating_capacity + COALESCE(v.additional_capacity, 0)) ORDER BY v.vehicle_code)
        FROM public.tr_vehicle v WHERE v.inst_id = c.ins AND v.status = 'ACTIVE'), '[]'));
  ELSE
    v_rows := jsonb_build_object('rows', v_rows, 'vehicles', '[]'::jsonb);
  END IF;
  v_counts := jsonb_build_object('LEAVE', n_leave, 'EXPENSE', n_exp, 'FUEL', n_fuel, 'SERVICE', v_n, 'VEHICLE_CHANGE', n_vcr,
                                 'EXTRA_RIDER', n_rider);
  RETURN jsonb_build_object('kind', v_kind, 'rows', v_rows->'rows', 'vehicles', v_rows->'vehicles', 'counts', v_counts);
END $$;

-- The office decides: {kind, id, day (the row's, for its year), decision,
-- remarks, alternate_vehicle_id}.
--   LEAVE           APPLIED -> APPROVED | REJECTED. Approved: the answer
--                   lists the trips already made on those days that have
--                   the crew member (change them in Daily Trips); trips
--                   made later leave them out. APPROVED -> CANCELLED: the
--                   office takes back a leave not over yet (with why).
--                   Also from Daily Trips' Staff Leave tab (transport_40):
--                   a LEAVE needs Crew Requests or Daily Trips.
--   EXPENSE         PENDING -> APPROVED | REJECTED; APPROVED -> REIMBURSED.
--   FUEL, SERVICE   PENDING -> VERIFIED | REJECTED.
--   VEHICLE_CHANGE  REQUESTED -> APPROVED (with the vehicle) | REJECTED;
--                   APPROVED -> CLOSED (no more trips with it). Approved:
--                   the trips already made, today or later, not started,
--                   of that vehicle (and schedules) on those days get the
--                   vehicle (as Daily Trips changes them: seats, not on
--                   another trip ...; it needs Daily Trips too), keeping
--                   their usual one (original_vehicle_id); trips made later
--                   get it when they are made.
--   EXTRA_RIDER     PENDING -> APPROVED | REJECTED.
-- REJECTED needs remarks. -> {status, trips: [...]}.
CREATE OR REPLACE FUNCTION transport_core.crew_request_decide(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_kind text; v_id bigint; v_day date; v_to text; v_rem text; v_sch text; v_now text; r record;
  v_alt bigint; a public.tr_vehicle; v_trips jsonb := '[]'; d record; v_n integer := 0; v_ids bigint[];
BEGIN
  v_kind := upper(COALESCE(p_row->>'kind', ''));
  SELECT * INTO c FROM transport_core._ctx(p_token,
    CASE WHEN v_kind = 'LEAVE' THEN ARRAY['Crew Requests', 'Daily Trips'] ELSE ARRAY['Crew Requests'] END);
  BEGIN
    v_id := NULLIF(p_row->>'id', '')::bigint;
    v_day := NULLIF(p_row->>'day', '')::date;
  EXCEPTION WHEN OTHERS THEN v_id := NULL;
  END;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Choose the request.'; END IF;
  v_to := upper(COALESCE(NULLIF(btrim(p_row->>'decision'), ''), ''));
  v_rem := NULLIF(btrim(COALESCE(p_row->>'remarks', '')), '');
  IF v_to = 'REJECTED' AND v_rem IS NULL THEN
    RAISE EXCEPTION 'Write why it is rejected: the crew member sees it.';
  END IF;
  IF v_kind <> 'SERVICE' THEN
    IF v_day IS NULL THEN RAISE EXCEPTION 'Choose the request.'; END IF;
    v_sch := transport_core._date_year(c.ins, v_day);
  END IF;

  IF v_kind = 'LEAVE' THEN
    EXECUTE format('SELECT l.status, l.staff_id, l.from_date, l.to_date FROM %I.tr_staff_leave l WHERE l.staff_leave_id = $1 AND l.inst_id = $2 FOR UPDATE', v_sch)
       INTO r USING v_id, c.ins;
    IF r.status IS NULL THEN RAISE EXCEPTION 'The leave was not found. Refresh and try again.'; END IF;
    IF r.status = 'APPROVED' AND v_to = 'CANCELLED' THEN
      -- taken back by the office: not a leave already over, and why (the crew member sees it)
      IF r.to_date < transport_core._today() THEN RAISE EXCEPTION 'This leave is over: it stays as it was.'; END IF;
      IF v_rem IS NULL THEN RAISE EXCEPTION 'Write why the leave is taken back: the crew member sees it.'; END IF;
    ELSIF r.status <> 'APPLIED' THEN
      RAISE EXCEPTION 'This leave is already %.', lower(r.status);
    ELSIF v_to NOT IN ('APPROVED', 'REJECTED') THEN
      RAISE EXCEPTION 'Approve or reject the leave.';
    END IF;
    EXECUTE format('UPDATE %I.tr_staff_leave SET status = $2, decided_by = $3, decided_at = now(), decision_remarks = $4, updated_by = $3
                     WHERE staff_leave_id = $1', v_sch) USING v_id, v_to, c.usr, v_rem;
    IF v_to = 'APPROVED' THEN
      EXECUTE format($q$
        SELECT COALESCE(jsonb_agg(format('%%s on %%s (%%s)', s.schedule_code, to_char(t.trip_date, 'DD-MM-YYYY'), lower(m.duty_role))
                 ORDER BY t.trip_date, t.planned_start_at), '[]')
          FROM %1$I.tr_trip t JOIN %1$I.tr_trip_staff m ON m.trip_id = t.trip_id AND m.staff_id = $1
          JOIN %1$I.tr_trip_schedule s ON s.schedule_id = t.schedule_id
         WHERE t.trip_date BETWEEN GREATEST($2, $4) AND $3 AND t.status = 'SCHEDULED' $q$, v_sch)
        INTO v_trips USING r.staff_id, r.from_date, r.to_date, transport_core._today();
    END IF;

  ELSIF v_kind = 'EXPENSE' THEN
    EXECUTE format('SELECT e.approval_status AS status FROM %I.tr_trip_expense e WHERE e.expense_id = $1 AND e.inst_id = $2 FOR UPDATE', v_sch)
       INTO r USING v_id, c.ins;
    IF r.status IS NULL THEN RAISE EXCEPTION 'The expense was not found. Refresh and try again.'; END IF;
    IF NOT ((r.status = 'PENDING' AND v_to IN ('APPROVED', 'REJECTED')) OR (r.status = 'APPROVED' AND v_to = 'REIMBURSED')) THEN
      RAISE EXCEPTION 'This expense is % already.', lower(r.status);
    END IF;
    EXECUTE format('UPDATE %I.tr_trip_expense SET approval_status = $2, approved_by = $3, approved_at = now(),
                      approver_remarks = COALESCE($4, approver_remarks), updated_by = $3
                     WHERE expense_id = $1', v_sch) USING v_id, v_to, c.usr, v_rem;

  ELSIF v_kind = 'FUEL' THEN
    EXECUTE format('SELECT f.verify_status AS status FROM %I.tr_fuel_log f WHERE f.fuel_log_id = $1 AND f.inst_id = $2 FOR UPDATE', v_sch)
       INTO r USING v_id, c.ins;
    IF r.status IS NULL THEN RAISE EXCEPTION 'The fuel entry was not found. Refresh and try again.'; END IF;
    IF r.status <> 'PENDING' OR v_to NOT IN ('VERIFIED', 'REJECTED') THEN
      RAISE EXCEPTION 'This fuel entry is % already.', lower(r.status);
    END IF;
    EXECUTE format('UPDATE %I.tr_fuel_log SET verify_status = $2, verified_by = $3, verified_at = now(), verify_remarks = $4, updated_by = $3
                     WHERE fuel_log_id = $1', v_sch) USING v_id, v_to, c.usr, v_rem;

  ELSIF v_kind = 'SERVICE' THEN
    SELECT x.verify_status AS status INTO r FROM public.tr_vehicle_service x WHERE x.service_id = v_id AND x.inst_id = c.ins FOR UPDATE;
    IF r.status IS NULL THEN RAISE EXCEPTION 'The service record was not found. Refresh and try again.'; END IF;
    IF r.status <> 'PENDING' OR v_to NOT IN ('VERIFIED', 'REJECTED') THEN
      RAISE EXCEPTION 'This service record is % already.', lower(r.status);
    END IF;
    UPDATE public.tr_vehicle_service SET verify_status = v_to, verified_by = c.usr, verified_at = now(), verify_remarks = v_rem, updated_by = c.usr
     WHERE service_id = v_id;

  ELSIF v_kind = 'VEHICLE_CHANGE' THEN
    EXECUTE format('SELECT q.* FROM %I.tr_vehicle_change_request q WHERE q.change_id = $1 AND q.inst_id = $2 FOR UPDATE', v_sch)
       INTO r USING v_id, c.ins;
    IF r.change_id IS NULL THEN RAISE EXCEPTION 'The request was not found. Refresh and try again.'; END IF;
    IF r.status = 'APPROVED' AND v_to = 'CLOSED' THEN
      EXECUTE format('UPDATE %I.tr_vehicle_change_request SET status = ''CLOSED'', decision_remarks = COALESCE($2, decision_remarks)
                       WHERE change_id = $1', v_sch) USING v_id, v_rem;
    ELSIF r.status <> 'REQUESTED' OR v_to NOT IN ('APPROVED', 'REJECTED') THEN
      RAISE EXCEPTION 'This request is % already.', lower(r.status);
    ELSIF v_to = 'REJECTED' THEN
      EXECUTE format('UPDATE %I.tr_vehicle_change_request SET status = ''REJECTED'', decided_by = $2, decided_at = now(), decision_remarks = $3
                       WHERE change_id = $1', v_sch) USING v_id, c.usr, v_rem;
    ELSE
      BEGIN
        v_alt := NULLIF(p_row->>'alternate_vehicle_id', '')::bigint;
      EXCEPTION WHEN OTHERS THEN v_alt := NULL;
      END;
      SELECT * INTO a FROM public.tr_vehicle v WHERE v.vehicle_id = v_alt AND v.inst_id = c.ins;
      IF a.vehicle_id IS NULL THEN RAISE EXCEPTION 'Choose the vehicle that runs the trips instead.'; END IF;
      IF a.vehicle_id = r.original_vehicle_id THEN RAISE EXCEPTION 'Choose another vehicle than the one to be replaced.'; END IF;
      IF a.status <> 'ACTIVE' THEN RAISE EXCEPTION '% is not in service (%).', a.vehicle_code, lower(replace(a.status, '_', ' ')); END IF;
      EXECUTE format('UPDATE %I.tr_vehicle_change_request SET status = ''APPROVED'', alternate_vehicle_id = $2, decided_by = $3,
                        decided_at = now(), decision_remarks = $4 WHERE change_id = $1', v_sch) USING v_id, a.vehicle_id, c.usr, v_rem;
      -- the trips already made: a day at a time, as Daily Trips changes a vehicle
      FOR d IN EXECUTE format('SELECT t.trip_date, array_agg(t.trip_id ORDER BY t.trip_id) AS ids FROM %I.tr_trip t
                                WHERE t.inst_id = $1 AND t.vehicle_id = $2 AND t.status = ''SCHEDULED''
                                  AND t.trip_date BETWEEN GREATEST($3, $5) AND $4
                                  AND ($6 IS NULL OR t.schedule_id = ANY ($6))
                                GROUP BY t.trip_date ORDER BY t.trip_date', v_sch)
                 USING c.ins, r.original_vehicle_id, r.from_date, r.to_date, transport_core._today(), r.schedule_ids LOOP
        PERFORM transport_core.trip_save(p_token, jsonb_build_object('trip_date', d.trip_date, 'trips',
          (SELECT jsonb_agg(jsonb_build_object('trip_id', i, 'vehicle_id', a.vehicle_id)) FROM unnest(d.ids) i)));
        EXECUTE format('UPDATE %I.tr_trip SET original_vehicle_id = COALESCE(original_vehicle_id, $2) WHERE trip_id = ANY ($1)', v_sch)
          USING d.ids, r.original_vehicle_id;
        v_n := v_n + cardinality(d.ids);
        EXECUTE format($q$SELECT %1$L::jsonb || COALESCE(jsonb_agg(format('%%s on %%s', s.schedule_code, to_char(t.trip_date, 'DD-MM-YYYY'))
                          ORDER BY t.planned_start_at), '[]')
                          FROM %2$I.tr_trip t JOIN %2$I.tr_trip_schedule s ON s.schedule_id = t.schedule_id WHERE t.trip_id = ANY ($1)$q$,
                       v_trips, v_sch) INTO v_trips USING d.ids;
      END LOOP;
      EXECUTE format('UPDATE %I.tr_vehicle_change_request SET trips_changed = $2 WHERE change_id = $1', v_sch) USING v_id, v_n;
    END IF;

  ELSIF v_kind = 'EXTRA_RIDER' THEN
    EXECUTE format('SELECT x.approval_status AS status FROM %1$I.tr_trip_student x JOIN %1$I.tr_trip t ON t.trip_id = x.trip_id
                     WHERE x.trip_student_id = $1 AND t.inst_id = $2 FOR UPDATE OF x', v_sch) INTO r USING v_id, c.ins;
    IF r.status IS NULL THEN RAISE EXCEPTION 'The rider was not found. Refresh and try again.'; END IF;
    IF r.status <> 'PENDING' OR v_to NOT IN ('APPROVED', 'REJECTED') THEN
      RAISE EXCEPTION 'This rider is % already.', lower(r.status);
    END IF;
    EXECUTE format('UPDATE %I.tr_trip_student SET approval_status = $2, approved_by = $3, approved_at = now(), approval_remarks = $4
                     WHERE trip_student_id = $1', v_sch) USING v_id, v_to, c.usr, v_rem;
  ELSE
    RAISE EXCEPTION 'Choose what to decide.';
  END IF;
  RETURN jsonb_build_object('status', v_to, 'trips', v_trips);
END $$;

-- ---------------------------------------------------------------------
-- 10. Public wrappers and the request gate
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tr_crew_leave_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_leave_save(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_leave_cancel(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_leave_cancel(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_fuel_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_fuel_save(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_service_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_service_save(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_service_update(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_service_update(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_vehicle_change_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_vehicle_change_save(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_vehicle_change_cancel(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_vehicle_change_cancel(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_requests(p_token text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_requests(p_token) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_history(p_token text, p_month text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_history(p_token, p_month) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_requests_admin(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_requests_admin(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_request_decide(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_request_decide(p_token, p_row) $$;

REVOKE ALL ON FUNCTION public.tr_crew_leave_save(text, jsonb), public.tr_crew_leave_cancel(text, jsonb),
                       public.tr_crew_fuel_save(text, jsonb), public.tr_crew_service_save(text, jsonb),
                       public.tr_crew_service_update(text, jsonb), public.tr_crew_vehicle_change_save(text, jsonb),
                       public.tr_crew_vehicle_change_cancel(text, jsonb), public.tr_crew_requests(text),
                       public.tr_crew_history(text, text), public.tr_crew_requests_admin(text, jsonb),
                       public.tr_crew_request_decide(text, jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_crew_leave_save(text, jsonb), public.tr_crew_leave_cancel(text, jsonb),
                          public.tr_crew_fuel_save(text, jsonb), public.tr_crew_service_save(text, jsonb),
                          public.tr_crew_service_update(text, jsonb), public.tr_crew_vehicle_change_save(text, jsonb),
                          public.tr_crew_vehicle_change_cancel(text, jsonb), public.tr_crew_requests(text),
                          public.tr_crew_history(text, text), public.tr_crew_requests_admin(text, jsonb),
                          public.tr_crew_request_decide(text, jsonb)
  TO anon, authenticated;

-- The crew app has no staff or parent session; each tr_crew_* function
-- checks the crew token itself (transport_33, section 7). The desktop's two
-- go through the staff session as every desktop call.
SELECT transport_core._gate_open(ARRAY['tr_crew_leave_save', 'tr_crew_leave_cancel', 'tr_crew_fuel_save', 'tr_crew_service_save',
                                       'tr_crew_service_update', 'tr_crew_vehicle_change_save', 'tr_crew_vehicle_change_cancel',
                                       'tr_crew_requests', 'tr_crew_history']);

-- As at the end of files 02, 33, 35 and 36.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

COMMIT;
