-- =====================================================================
--  SCHOOL TRANSPORT - the crew app (FIT Transport Crew), part 2:
--  the driver's trip  (docs/DRIVER_APP_DESIGN.md, phase 2)
--
--  check in -> pre-trip checklist -> start (odometer + meter photo) ->
--  cancel or abort with a reason -> expenses and SOS on the way ->
--  end (odometer + photo, running km, the post-trip "no child left on
--  the bus" check, and nobody still marked on board).
--
--    public.tr_settings       the app rules (Transport Setup): odometer photo
--                             required, km limit per trip, odometer tolerance,
--                             how early a trip may start, checklists required,
--                             expense auto-approve limit, transport in-charge
--    public.tr_checklist_item the school's pre- and post-trip checks
--                             (Transport Setup; a default list per school)
--    public.tr_crew_write     each crew write once: a write the phone sends
--                             again (same client_uuid) gets its first answer
--  Every year schema:
--    tr_trip                  odometer photos, started / ended by, the reason
--                             code of a cancelled or aborted trip (Daily
--                             Trips' Cancel asks for it too), when and who
--                             changed its status, the phone's times,
--                             running_km; triggers: a start reading below the
--                             vehicle's last one (less the tolerance) or a trip
--                             over the km limit is refused, the end reading
--                             becomes the vehicle's odometer
--    tr_trip_event            raised by, photo, client_uuid (SOS, breakdown)
--    tr_trip_checklist        new: the answers per trip and item
--    tr_trip_expense          new: toll, parking, puncture ... with bill photo
--
--  Crew functions (public, any client; the crew token is the check; each
--  write takes a client_uuid and a repeat returns the first answer):
--    tr_crew_check_in(token, row)       tr_crew_checklist_save(token, row)
--    tr_crew_trip_start(token, row)     tr_crew_trip_status(token, row)
--    tr_crew_close_check(token, row)    tr_crew_trip_end(token, row)
--    tr_crew_expense_save(token, row)   tr_crew_expenses(token, from, to)
--    tr_crew_event_save(token, row)
--  Desktop (menu Daily Trips): tr_trip_alert_ack(token, row), the office
--  has seen an SOS or a breakdown (Daily Trips lists them per trip).
--  Edge Function crew-upload only (service_role):
--    crew_upload_path(token, kind, photo_uuid)  where a photo goes in the
--    storage bucket transport-crew (public read under a random name; only
--    crew-upload's signed URLs write to it)
--
--  Errors are 'CODE: message' (ODOMETER_BELOW_LAST, CHECKLIST_FAILED,
--  CLOSE_BLOCKED, ...), as in transport_33.
--
--  Safe to run again.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. The app rules (Transport Setup)
-- ---------------------------------------------------------------------
ALTER TABLE public.tr_settings
  ADD COLUMN IF NOT EXISTS require_odometer_photo       boolean       NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS max_trip_km                  smallint      NOT NULL DEFAULT 150,
  ADD COLUMN IF NOT EXISTS odometer_tolerance_km        smallint      NOT NULL DEFAULT 5,
  ADD COLUMN IF NOT EXISTS trip_start_early_min         smallint      NOT NULL DEFAULT 30,
  ADD COLUMN IF NOT EXISTS require_pre_trip_checklist   boolean       NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS require_child_check_on_close boolean       NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS expense_auto_approve_limit   numeric(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS transport_incharge_mobile    varchar(15);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_settings_app_rules' AND conrelid = 'public.tr_settings'::regclass) THEN
    ALTER TABLE public.tr_settings ADD CONSTRAINT ck_settings_app_rules
      CHECK (max_trip_km > 0 AND odometer_tolerance_km >= 0 AND trip_start_early_min >= 0 AND expense_auto_approve_limit >= 0);
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- 2. The school's checklist items (a master, in public)
-- ---------------------------------------------------------------------
-- PRE_TRIP items are answered before the start, POST_TRIP ones at the end.
-- A mandatory item that FAILs stops the start; at the end every mandatory
-- post-trip item must be OK (when require_child_check_on_close).
CREATE TABLE IF NOT EXISTS public.tr_checklist_item (
  item_id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  inst_id      bigint       NOT NULL,
  phase        varchar(10)  NOT NULL CHECK (phase IN ('PRE_TRIP', 'POST_TRIP')),
  item_code    varchar(30)  NOT NULL,
  item_text    varchar(200) NOT NULL,
  applies_to   varchar(10)  NOT NULL DEFAULT 'ANY' CHECK (applies_to IN ('ANY', 'PICKUP', 'DROP')),
  for_role     varchar(12)  NOT NULL DEFAULT 'DRIVER' CHECK (for_role IN ('DRIVER', 'ATTENDER', 'ANY')),
  is_mandatory boolean      NOT NULL DEFAULT true,
  needs_photo  boolean      NOT NULL DEFAULT false,
  sort_order   smallint     NOT NULL DEFAULT 0,
  is_active    boolean      NOT NULL DEFAULT true,
  created_at   timestamptz  NOT NULL DEFAULT now(),
  created_by   bigint,
  updated_at   timestamptz  NOT NULL DEFAULT now(),
  updated_by   bigint,
  CONSTRAINT uq_checklist_item UNIQUE (inst_id, item_code)
);
CREATE OR REPLACE TRIGGER trg_tr_checklist_item_upd
  BEFORE UPDATE ON public.tr_checklist_item
  FOR EACH ROW EXECUTE FUNCTION transport_core.fn_set_updated_at();

-- Each crew write once (public: a write may name any year's trip).
CREATE TABLE IF NOT EXISTS public.tr_crew_write (
  client_uuid uuid        PRIMARY KEY,
  staff_id    bigint      NOT NULL REFERENCES public.tr_staff(staff_id),
  rpc         varchar(30) NOT NULL,
  result      jsonb,
  created_at  timestamptz NOT NULL DEFAULT now()
);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tr_checklist_item', 'tr_crew_write'] LOOP
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;

-- The usual checks of a school bus, for a school that has none yet (this
-- file for the schools there are; settings_get for a school that opens
-- Transport Setup for the first time). The office changes them in Transport
-- Setup. Returns how many were added.
CREATE OR REPLACE FUNCTION transport_core._checklist_defaults(p_inst bigint)
RETURNS integer LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE n integer;
BEGIN
  IF EXISTS (SELECT 1 FROM public.tr_checklist_item WHERE inst_id = p_inst) THEN RETURN 0; END IF;
  INSERT INTO public.tr_checklist_item (inst_id, phase, item_code, item_text, for_role, is_mandatory, sort_order)
  VALUES
    (p_inst, 'PRE_TRIP',  'TYRES',         'Tyres are fine: no flat or damaged tyre', 'DRIVER', true, 10),
    (p_inst, 'PRE_TRIP',  'BRAKES',        'Brakes work', 'DRIVER', true, 20),
    (p_inst, 'PRE_TRIP',  'LIGHTS',        'Headlights, indicators and brake lights work', 'DRIVER', true, 30),
    (p_inst, 'PRE_TRIP',  'DOORS',         'Doors and the emergency exit open and close properly', 'DRIVER', true, 40),
    (p_inst, 'PRE_TRIP',  'FIRST_AID',     'First-aid box is in the bus', 'DRIVER', true, 50),
    (p_inst, 'PRE_TRIP',  'FIRE_EXT',      'Fire extinguisher is in the bus', 'DRIVER', true, 60),
    (p_inst, 'PRE_TRIP',  'FUEL',          'Enough fuel for the trip', 'DRIVER', true, 70),
    (p_inst, 'PRE_TRIP',  'DOCUMENTS',     'Vehicle papers (RC, permit, insurance, fitness) are in the bus', 'DRIVER', false, 80),
    (p_inst, 'PRE_TRIP',  'CLEAN',         'The bus is clean inside', 'DRIVER', false, 90),
    (p_inst, 'POST_TRIP', 'NO_CHILD_LEFT', 'Walked to the last seat: no child is left in the bus', 'ANY', true, 10),
    (p_inst, 'POST_TRIP', 'LOCKED',        'Windows closed and the bus locked', 'DRIVER', false, 20);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

SELECT transport_core._checklist_defaults(s.inst_id) FROM public.tr_settings s;
SELECT transport_core._checklist_defaults(x.inst_id)
  FROM (SELECT DISTINCT inst_id FROM public.tr_vehicle) x
 WHERE NOT EXISTS (SELECT 1 FROM public.tr_settings s WHERE s.inst_id = x.inst_id);

-- ---------------------------------------------------------------------
-- 3. Every year schema: trip columns, events, checklist answers, expenses
-- ---------------------------------------------------------------------
-- A start reading below the vehicle's last reading (less the school's
-- tolerance) is refused, and so is a trip longer than the km limit. The end
-- reading becomes the vehicle's odometer (never lower).
CREATE OR REPLACE FUNCTION transport_core.fn_trip_odometer_check()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v_last numeric; v_code text; v_tol numeric; v_max numeric;
BEGIN
  SELECT v.odometer_km, v.vehicle_code INTO v_last, v_code FROM public.tr_vehicle v WHERE v.vehicle_id = NEW.vehicle_id;
  SELECT s.odometer_tolerance_km, s.max_trip_km INTO v_tol, v_max FROM public.tr_settings s WHERE s.inst_id = NEW.inst_id;
  v_tol := COALESCE(v_tol, 5);
  v_max := COALESCE(v_max, 150);
  IF NEW.start_odometer_km IS NOT NULL AND NEW.start_odometer_km IS DISTINCT FROM OLD.start_odometer_km
     AND v_last IS NOT NULL AND NEW.start_odometer_km < v_last - v_tol THEN
    RAISE EXCEPTION 'ODOMETER_BELOW_LAST: % km is below % km, the last reading of %. Check the reading.',
      NEW.start_odometer_km, v_last, v_code USING ERRCODE = 'P0001';
  END IF;
  IF NEW.end_odometer_km IS NOT NULL AND NEW.start_odometer_km IS NOT NULL
     AND NEW.end_odometer_km IS DISTINCT FROM OLD.end_odometer_km
     AND NEW.end_odometer_km - NEW.start_odometer_km > v_max THEN
    RAISE EXCEPTION 'ODOMETER_JUMP: % km for one trip is more than the limit of % km. Check the reading.',
      NEW.end_odometer_km - NEW.start_odometer_km, v_max USING ERRCODE = 'P0001';
  END IF;
  IF NEW.end_odometer_km IS NOT NULL AND NEW.end_odometer_km IS DISTINCT FROM OLD.end_odometer_km THEN
    UPDATE public.tr_vehicle SET odometer_km = GREATEST(COALESCE(odometer_km, 0), NEW.end_odometer_km)
     WHERE vehicle_id = NEW.vehicle_id AND odometer_km IS DISTINCT FROM GREATEST(COALESCE(odometer_km, 0), NEW.end_odometer_km);
  END IF;
  RETURN NEW;
END $$;

-- When the status changes: when it did, and the reason code only while the
-- trip is cancelled or aborted. A cancel that names no reason (an older
-- desktop app) gets OTHER, so every cancelled trip has one.
CREATE OR REPLACE FUNCTION transport_core.fn_trip_status_mark()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status THEN
    NEW.status_changed_at := now();
    IF NEW.status IN ('CANCELLED', 'ABORTED') THEN
      NEW.status_reason_code := COALESCE(NEW.status_reason_code, 'OTHER');
    ELSE
      NEW.status_reason_code := NULL;
    END IF;
  END IF;
  RETURN NEW;
END $$;

DO $$
DECLARE s text;
BEGIN
  FOR s IN SELECT nspname FROM pg_namespace WHERE nspname ~ '^transport\d{8}$' ORDER BY nspname LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip', s)) IS NULL;

    -- the trip
    EXECUTE format('ALTER TABLE %1$I.tr_trip
      ADD COLUMN IF NOT EXISTS start_odometer_photo_url   text,
      ADD COLUMN IF NOT EXISTS end_odometer_photo_url     text,
      ADD COLUMN IF NOT EXISTS started_by_staff_id        bigint REFERENCES public.tr_staff(staff_id),
      ADD COLUMN IF NOT EXISTS ended_by_staff_id          bigint REFERENCES public.tr_staff(staff_id),
      ADD COLUMN IF NOT EXISTS status_reason_code         varchar(20),
      ADD COLUMN IF NOT EXISTS status_changed_at          timestamptz,
      ADD COLUMN IF NOT EXISTS status_changed_by          bigint,
      ADD COLUMN IF NOT EXISTS status_changed_by_staff_id bigint REFERENCES public.tr_staff(staff_id),
      ADD COLUMN IF NOT EXISTS start_client_at            timestamptz,
      ADD COLUMN IF NOT EXISTS end_client_at              timestamptz,
      ADD COLUMN IF NOT EXISTS running_km                 numeric(10,1)
        GENERATED ALWAYS AS (end_odometer_km - start_odometer_km) STORED', s);
    -- trips cancelled before this file: reason OTHER (their words stay in cancel_reason)
    EXECUTE format('UPDATE %I.tr_trip SET status_reason_code = ''OTHER''
                     WHERE status IN (''CANCELLED'', ''ABORTED'') AND status_reason_code IS NULL', s);
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_odometer' AND conrelid = format('%I.tr_trip', s)::regclass) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip ADD CONSTRAINT ck_trip_odometer
        CHECK (end_odometer_km IS NULL OR start_odometer_km IS NULL OR end_odometer_km >= start_odometer_km)', s);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_reason_code' AND conrelid = format('%I.tr_trip', s)::regclass) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip ADD CONSTRAINT ck_trip_reason_code CHECK (status_reason_code IN
        (''BREAKDOWN'', ''ACCIDENT'', ''NO_DRIVER'', ''HOLIDAY'', ''WEATHER'', ''ROAD_BLOCK'', ''STRIKE'',
         ''VEHICLE_UNAVAILABLE'', ''MEDICAL'', ''OTHER''))', s);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_trip_reason_needed' AND conrelid = format('%I.tr_trip', s)::regclass) THEN
      EXECUTE format('ALTER TABLE %I.tr_trip ADD CONSTRAINT ck_trip_reason_needed
        CHECK (status NOT IN (''CANCELLED'', ''ABORTED'') OR status_reason_code IS NOT NULL)', s);
    END IF;
    EXECUTE format('CREATE OR REPLACE TRIGGER trg_trip_odometer BEFORE UPDATE OF start_odometer_km, end_odometer_km ON %I.tr_trip
                    FOR EACH ROW EXECUTE FUNCTION transport_core.fn_trip_odometer_check()', s);
    EXECUTE format('CREATE OR REPLACE TRIGGER trg_trip_status_mark BEFORE UPDATE ON %I.tr_trip
                    FOR EACH ROW EXECUTE FUNCTION transport_core.fn_trip_status_mark()', s);

    -- events raised from the app (SOS, breakdown, ...)
    EXECUTE format('ALTER TABLE %I.tr_trip_event
      ADD COLUMN IF NOT EXISTS raised_by_staff_id bigint REFERENCES public.tr_staff(staff_id),
      ADD COLUMN IF NOT EXISTS photo_url          text,
      ADD COLUMN IF NOT EXISTS client_uuid        uuid', s);
    EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uq_event_client ON %I.tr_trip_event (client_uuid) WHERE client_uuid IS NOT NULL', s);

    -- the checklist answers of a trip
    IF to_regclass(format('%I.tr_trip_checklist', s)) IS NULL THEN
      EXECUTE format($t$CREATE TABLE %1$I.tr_trip_checklist (
        trip_id    bigint      NOT NULL REFERENCES %1$I.tr_trip(trip_id) ON DELETE CASCADE,
        item_id    bigint      NOT NULL REFERENCES public.tr_checklist_item(item_id),
        result     varchar(4)  NOT NULL CHECK (result IN ('OK', 'FAIL', 'NA')),
        remarks    text,
        photo_url  text,
        checked_by bigint      NOT NULL REFERENCES public.tr_staff(staff_id),
        checked_at timestamptz NOT NULL DEFAULT now(),
        PRIMARY KEY (trip_id, item_id))$t$, s);
      EXECUTE format('CREATE INDEX ix_trip_checklist_item ON %I.tr_trip_checklist (item_id)', s);
      EXECUTE format('ALTER TABLE %I.tr_trip_checklist ENABLE ROW LEVEL SECURITY', s);
      EXECUTE format('REVOKE ALL ON TABLE %I.tr_trip_checklist FROM PUBLIC, anon, authenticated', s);
    END IF;

    -- the crew's expenses (with or without a trip)
    IF to_regclass(format('%I.tr_trip_expense', s)) IS NULL THEN
      EXECUTE format($t$CREATE TABLE %1$I.tr_trip_expense (
        expense_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        inst_id             bigint        NOT NULL,
        trip_id             bigint        REFERENCES %1$I.tr_trip(trip_id),
        vehicle_id          bigint        NOT NULL REFERENCES public.tr_vehicle(vehicle_id),
        expense_date        date          NOT NULL,
        expense_type        varchar(15)   NOT NULL
                            CHECK (expense_type IN ('TOLL', 'PARKING', 'PUNCTURE', 'WASH', 'MINOR_REPAIR',
                                                    'FOOD_ALLOWANCE', 'POLICE_CHALLAN', 'OTHER')),
        amount              numeric(10,2) NOT NULL CHECK (amount > 0),
        payment_mode        varchar(12)   CHECK (payment_mode IN ('CASH', 'FASTAG', 'UPI', 'CARD', 'CREDIT')),
        bill_no             varchar(40),
        bill_photo_url      text,
        remarks             text,
        latitude            numeric(9,6),
        longitude           numeric(9,6),
        entered_by_staff_id bigint        NOT NULL REFERENCES public.tr_staff(staff_id),
        approval_status     varchar(10)   NOT NULL DEFAULT 'PENDING'
                            CHECK (approval_status IN ('PENDING', 'APPROVED', 'REJECTED', 'REIMBURSED')),
        approved_by         bigint,
        approved_at         timestamptz,
        approver_remarks    text,
        client_uuid         uuid          UNIQUE,
        client_at           timestamptz,
        created_at          timestamptz   NOT NULL DEFAULT now(),
        updated_at          timestamptz   NOT NULL DEFAULT now(),
        updated_by          bigint,
        CONSTRAINT ck_expense_other_remarks CHECK (expense_type <> 'OTHER' OR remarks IS NOT NULL))$t$, s);
      EXECUTE format('CREATE INDEX ix_expense_trip ON %I.tr_trip_expense (trip_id)', s);
      EXECUTE format('CREATE INDEX ix_expense_staff ON %I.tr_trip_expense (entered_by_staff_id, expense_date)', s);
      EXECUTE format('CREATE INDEX ix_expense_pending ON %I.tr_trip_expense (inst_id, expense_date) WHERE approval_status = ''PENDING''', s);
      EXECUTE format('CREATE TRIGGER trg_tr_trip_expense_upd BEFORE UPDATE ON %I.tr_trip_expense
                      FOR EACH ROW EXECUTE FUNCTION transport_core.fn_set_updated_at()', s);
      EXECUTE format('ALTER TABLE %I.tr_trip_expense ENABLE ROW LEVEL SECURITY', s);
      EXECUTE format('REVOKE ALL ON TABLE %I.tr_trip_expense FROM PUBLIC, anon, authenticated', s);
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 4. The photos: storage bucket transport-crew
-- ---------------------------------------------------------------------
-- Public read under a random name (a v4 UUID), like the desktop's transport
-- files in InstitutionLogos/transport/, so the office's screens can show a
-- bill or a meter; written only through crew-upload's signed upload URLs
-- (no storage policy lets anon or authenticated write). JPEG or PNG, 1 MB.
DO $$
BEGIN
  IF to_regclass('storage.buckets') IS NOT NULL THEN
    INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    VALUES ('transport-crew', 'transport-crew', true, 1048576, ARRAY['image/jpeg', 'image/png'])
    ON CONFLICT (id) DO UPDATE
      SET public = true, file_size_limit = 1048576, allowed_mime_types = ARRAY['image/jpeg', 'image/png'];
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- 5. Helpers of the crew writes
-- ---------------------------------------------------------------------
-- The write's client_uuid (BAD_REQUEST when there is none).
CREATE OR REPLACE FUNCTION transport_core._crew_uuid(p_row jsonb)
RETURNS uuid LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  RETURN (p_row->>'client_uuid')::uuid;
EXCEPTION WHEN invalid_text_representation THEN
  RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
END $$;

-- The first answer to this write, when the phone sent it before.
CREATE OR REPLACE FUNCTION transport_core._crew_seen(p_uuid uuid, p_staff bigint, p_rpc text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE w public.tr_crew_write;
BEGIN
  IF p_uuid IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO w FROM public.tr_crew_write WHERE client_uuid = p_uuid;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF w.staff_id <> p_staff OR w.rpc <> p_rpc THEN
    RAISE EXCEPTION 'BAD_REQUEST: This record was already sent for something else.' USING ERRCODE = 'P0001';
  END IF;
  RETURN w.result;
END $$;

-- Remembers the answer. Now and then the ones older than 60 days go (a
-- phone retries for a week at most).
CREATE OR REPLACE FUNCTION transport_core._crew_done(p_uuid uuid, p_staff bigint, p_rpc text, p_result jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  INSERT INTO public.tr_crew_write (client_uuid, staff_id, rpc, result) VALUES (p_uuid, p_staff, p_rpc, p_result);
  IF random() < 0.02 THEN
    DELETE FROM public.tr_crew_write WHERE created_at < now() - interval '60 days';
  END IF;
  RETURN p_result;
END $$;

-- The phone's own time of the write (client_at), as sent; NULL when it is
-- not a time.
CREATE OR REPLACE FUNCTION transport_core._crew_raw_at(p_row jsonb)
RETURNS timestamptz LANGUAGE plpgsql STABLE AS $$
BEGIN
  RETURN NULLIF(p_row->>'client_at', '')::timestamptz;
EXCEPTION WHEN OTHERS THEN
  RETURN NULL;
END $$;

-- When it happened (client_at): the phone may have had no signal. Not in
-- the future, and at most 36 hours back; otherwise now.
CREATE OR REPLACE FUNCTION transport_core._crew_client_at(p_row jsonb)
RETURNS timestamptz LANGUAGE plpgsql STABLE AS $$
DECLARE v timestamptz := transport_core._crew_raw_at(p_row);
BEGIN
  IF v IS NULL OR v > now() + interval '5 minutes' OR v < now() - interval '36 hours' THEN RETURN now(); END IF;
  RETURN LEAST(v, now());
END $$;

-- A number from the row (NULL when blank; BAD_NUMBER when not a number).
CREATE OR REPLACE FUNCTION transport_core._crew_num(p_row jsonb, p_key text, p_label text)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  RETURN NULLIF(btrim(p_row->>p_key), '')::numeric;
EXCEPTION WHEN invalid_text_representation THEN
  RAISE EXCEPTION 'BAD_NUMBER: % is not a number.', p_label USING ERRCODE = 'P0001';
END $$;

-- A photo link: a file of this school in the bucket transport-crew (from
-- crew-upload), or NULL.
CREATE OR REPLACE FUNCTION transport_core._crew_photo(p_url text, p_ins bigint)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := NULLIF(btrim(COALESCE(p_url, '')), '');
BEGIN
  IF v IS NULL THEN RETURN NULL; END IF;
  IF length(v) > 400 OR v !~ ('^https://[^/?#]+/storage/v1/object/public/transport-crew/' || p_ins || '/[0-9]{4}-[0-9]{2}/[a-z]+/[0-9a-f-]{36}\.(jpg|png)$') THEN
    RAISE EXCEPTION 'BAD_PHOTO: The photo was not uploaded properly. Take it again.' USING ERRCODE = 'P0001';
  END IF;
  RETURN v;
END $$;

-- The trip a crew write is about ({trip_id, trip_date} of the row), locked
-- for the write, with the crew member's roles on it. NOT_ON_TRIP when it is
-- not one of theirs.
CREATE OR REPLACE FUNCTION transport_core._crew_trip(
  p_staff bigint, p_ins bigint, p_row jsonb,
  OUT sch text, OUT trip_id bigint, OUT trip_date date, OUT direction text, OUT status text, OUT vehicle_id bigint,
  OUT vehicle_code text, OUT planned_start_at timestamptz, OUT actual_start_at timestamptz,
  OUT start_odometer_km numeric, OUT schedule_code text, OUT roles text[])
RETURNS record LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v_id bigint; v_date date; r record;
BEGIN
  BEGIN
    v_id := NULLIF(p_row->>'trip_id', '')::bigint;
    v_date := NULLIF(p_row->>'trip_date', '')::date;
  EXCEPTION WHEN OTHERS THEN v_id := NULL;
  END;
  IF v_id IS NULL OR v_date IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST: The trip is missing. Refresh the trips and try again.' USING ERRCODE = 'P0001';
  END IF;
  sch := transport_core._date_year(p_ins::integer, v_date);
  EXECUTE format('SELECT t.trip_id, t.trip_date, t.direction, t.status, t.vehicle_id, v.vehicle_code, t.planned_start_at,
                         t.actual_start_at, t.start_odometer_km, s.schedule_code,
                         ARRAY(SELECT m.duty_role::text FROM %1$I.tr_trip_staff m WHERE m.trip_id = t.trip_id AND m.staff_id = $3 ORDER BY 1) AS roles
                    FROM %1$I.tr_trip t
                    JOIN %1$I.tr_trip_schedule s ON s.schedule_id = t.schedule_id
                    JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id
                   WHERE t.trip_id = $1 AND t.inst_id = $2 AND t.trip_date = $4
                     FOR UPDATE OF t', sch)
     INTO r USING v_id, p_ins, p_staff, v_date;
  IF r.trip_id IS NULL OR cardinality(r.roles) = 0 THEN
    RAISE EXCEPTION 'NOT_ON_TRIP: This trip is not one of yours any more. Refresh the trips.' USING ERRCODE = 'P0001';
  END IF;
  trip_id := r.trip_id; trip_date := r.trip_date; direction := r.direction; status := r.status;
  vehicle_id := r.vehicle_id; vehicle_code := r.vehicle_code; planned_start_at := r.planned_start_at;
  actual_start_at := r.actual_start_at; start_odometer_km := r.start_odometer_km;
  schedule_code := r.schedule_code; roles := r.roles;
END $$;

-- HH:MI in India.
CREATE OR REPLACE FUNCTION transport_core._ist_hm(p timestamptz)
RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT to_char(p AT TIME ZONE 'Asia/Kolkata', 'HH24:MI') $$;

-- Latitude and longitude from the row, only when both are sensible.
CREATE OR REPLACE FUNCTION transport_core._crew_pos(p_row jsonb, OUT lat numeric, OUT lng numeric)
RETURNS record LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  BEGIN
    lat := NULLIF(p_row->>'latitude', '')::numeric;
    lng := NULLIF(p_row->>'longitude', '')::numeric;
  EXCEPTION WHEN OTHERS THEN lat := NULL; lng := NULL;
  END;
  IF lat IS NULL OR lng IS NULL OR lat NOT BETWEEN -90 AND 90 OR lng NOT BETWEEN -180 AND 180 THEN
    lat := NULL; lng := NULL;
  ELSE
    lat := round(lat, 6); lng := round(lng, 6);
  END IF;
END $$;

-- The mandatory checklist items of a phase that a trip has not answered
-- well yet: {missing: [texts], failed: [texts]}. NA counts as answered.
CREATE OR REPLACE FUNCTION transport_core._checklist_gaps(p_sch text, p_trip_id bigint, p_ins bigint, p_phase text, p_direction text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v jsonb;
BEGIN
  EXECUTE format($q$
    SELECT jsonb_build_object(
      'missing', COALESCE(jsonb_agg(i.item_text ORDER BY i.sort_order, i.item_id) FILTER (WHERE a.result IS NULL), '[]'::jsonb),
      'failed',  COALESCE(jsonb_agg(i.item_text ORDER BY i.sort_order, i.item_id) FILTER (WHERE a.result = 'FAIL'), '[]'::jsonb))
      FROM public.tr_checklist_item i
      LEFT JOIN %I.tr_trip_checklist a ON a.trip_id = $1 AND a.item_id = i.item_id
     WHERE i.inst_id = $2 AND i.phase = $3 AND i.is_active AND i.is_mandatory AND i.applies_to IN ('ANY', $4)$q$, p_sch)
    INTO v USING p_trip_id, p_ins, p_phase, p_direction;
  RETURN v;
END $$;

-- Saves checklist answers [{item_id, result OK|FAIL|NA, remarks, photo_url}]
-- of one phase for a trip (an answer given again replaces the first).
-- A failed item needs remarks; an item that needs a photo needs one unless NA.
CREATE OR REPLACE FUNCTION transport_core._checklist_put(
  p_sch text, p_trip_id bigint, p_ins bigint, p_staff bigint, p_phase text, p_items jsonb, p_at timestamptz)
RETURNS integer LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE x jsonb; i public.tr_checklist_item; v_res text; v_rem text; v_photo text; n integer := 0;
BEGIN
  IF p_items IS NULL OR jsonb_typeof(p_items) = 'null' THEN RETURN 0; END IF;
  IF jsonb_typeof(p_items) <> 'array' THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  FOR x IN SELECT e FROM jsonb_array_elements(p_items) e LOOP
    i := NULL;
    BEGIN
      SELECT * INTO i FROM public.tr_checklist_item c
       WHERE c.item_id = (x->>'item_id')::bigint AND c.inst_id = p_ins AND c.phase = p_phase;
    EXCEPTION WHEN OTHERS THEN i := NULL;
    END;
    IF i.item_id IS NULL THEN
      RAISE EXCEPTION 'CHECKLIST_CHANGED: The checklist was changed by the office. Refresh the trips.' USING ERRCODE = 'P0001';
    END IF;
    v_res := upper(btrim(COALESCE(x->>'result', '')));
    IF v_res NOT IN ('OK', 'FAIL', 'NA') THEN
      RAISE EXCEPTION 'CHECKLIST_INCOMPLETE: Answer "%".', i.item_text USING ERRCODE = 'P0001';
    END IF;
    v_rem := left(NULLIF(btrim(COALESCE(x->>'remarks', '')), ''), 500);
    IF v_res = 'FAIL' AND v_rem IS NULL THEN
      RAISE EXCEPTION 'REMARKS_REQUIRED: Write what is wrong with "%".', i.item_text USING ERRCODE = 'P0001';
    END IF;
    v_photo := transport_core._crew_photo(x->>'photo_url', p_ins);
    IF i.needs_photo AND v_res <> 'NA' AND v_photo IS NULL THEN
      RAISE EXCEPTION 'PHOTO_REQUIRED: Take a photo for "%".', i.item_text USING ERRCODE = 'P0001';
    END IF;
    EXECUTE format('INSERT INTO %I.tr_trip_checklist AS a (trip_id, item_id, result, remarks, photo_url, checked_by, checked_at)
                    VALUES ($1, $2, $3, $4, $5, $6, $7)
                    ON CONFLICT (trip_id, item_id) DO UPDATE
                       SET result = EXCLUDED.result, remarks = EXCLUDED.remarks, photo_url = EXCLUDED.photo_url,
                           checked_by = EXCLUDED.checked_by, checked_at = EXCLUDED.checked_at', p_sch)
      USING p_trip_id, i.item_id, v_res, v_rem, v_photo, p_staff, p_at;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

-- What stops a trip from being closed, as [{code, message, names}]:
-- students or staff still marked on the bus (BOARDED), and, when the school
-- asks for the child check, the mandatory post-trip items not answered OK.
CREATE OR REPLACE FUNCTION transport_core._crew_close_problems(p_sch text, p_trip_id bigint, p_ins bigint, p_direction text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v_app text; v_names jsonb; v_out jsonb := '[]'; v_child boolean;
BEGIN
  SELECT iy.iyrschema INTO v_app FROM public.institutionyear iy
   WHERE iy.ins_id = p_ins AND transport_core.year_schema(iy.yrlabel) = p_sch ORDER BY iy.yrlabel DESC LIMIT 1;
  -- students
  IF v_app IS NOT NULL AND to_regclass(format('%I.students', v_app)) IS NOT NULL THEN
    EXECUTE format('SELECT jsonb_agg(COALESCE(s.stuname, ''Student '' || x.student_id) ORDER BY s.stuname)
                      FROM %1$I.tr_trip_student x LEFT JOIN %2$I.students s ON s.stu_id = x.student_id
                     WHERE x.trip_id = $1 AND x.status = ''BOARDED''', p_sch, v_app) INTO v_names USING p_trip_id;
  ELSE
    EXECUTE format('SELECT jsonb_agg(''Student '' || x.student_id ORDER BY x.student_id)
                      FROM %I.tr_trip_student x WHERE x.trip_id = $1 AND x.status = ''BOARDED''', p_sch) INTO v_names USING p_trip_id;
  END IF;
  IF v_names IS NOT NULL THEN
    v_out := v_out || jsonb_build_object(
      'code', CASE WHEN p_direction = 'PICKUP' THEN 'STUDENT_NOT_ALIGHTED_AT_SCHOOL' ELSE 'STUDENT_STILL_ON_BOARD' END,
      'message', CASE WHEN p_direction = 'PICKUP' THEN 'Not marked off the bus at school' ELSE 'Still marked on the bus' END,
      'names', v_names);
  END IF;
  -- staff riders (transport_24)
  v_names := NULL;
  IF to_regclass(format('%I.tr_trip_staff_rider', p_sch)) IS NOT NULL THEN
    IF v_app IS NOT NULL AND to_regclass(format('%I.staffmast', v_app)) IS NOT NULL THEN
      EXECUTE format('SELECT jsonb_agg(COALESCE(m.stafname, ''Staff '' || x.staf_id) ORDER BY m.stafname)
                        FROM %1$I.tr_trip_staff_rider x LEFT JOIN %2$I.staffmast m ON m.staf_id = x.staf_id
                       WHERE x.trip_id = $1 AND x.status = ''BOARDED''', p_sch, v_app) INTO v_names USING p_trip_id;
    ELSE
      EXECUTE format('SELECT jsonb_agg(''Staff '' || x.staf_id ORDER BY x.staf_id)
                        FROM %I.tr_trip_staff_rider x WHERE x.trip_id = $1 AND x.status = ''BOARDED''', p_sch) INTO v_names USING p_trip_id;
    END IF;
  END IF;
  IF v_names IS NOT NULL THEN
    v_out := v_out || jsonb_build_object('code', 'STAFF_STILL_ON_BOARD', 'message', 'Staff still marked on the bus', 'names', v_names);
  END IF;
  -- the post-trip checks
  SELECT s.require_child_check_on_close INTO v_child FROM public.tr_settings s WHERE s.inst_id = p_ins;
  IF COALESCE(v_child, true) THEN
    v_names := transport_core._checklist_gaps(p_sch, p_trip_id, p_ins, 'POST_TRIP', p_direction);
    IF jsonb_array_length(v_names->'missing') + jsonb_array_length(v_names->'failed') > 0 THEN
      v_out := v_out || jsonb_build_object('code', 'POST_TRIP_CHECK_MISSING', 'message', 'Post-trip checks not done',
                                           'names', (v_names->'missing') || (v_names->'failed'));
    END IF;
  END IF;
  RETURN v_out;
END $$;

-- An event of the trip (TRIP_START, TRIP_END, SOS, ...), raised by a crew member.
CREATE OR REPLACE FUNCTION transport_core._crew_event(
  p_sch text, p_ins bigint, p_trip_id bigint, p_type text, p_severity text, p_at timestamptz,
  p_staff bigint, p_lat numeric, p_lng numeric, p_details jsonb, p_photo text DEFAULT NULL, p_uuid uuid DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v bigint;
BEGIN
  EXECUTE format('INSERT INTO %I.tr_trip_event (inst_id, trip_id, event_type, severity, event_at, latitude, longitude,
                                               details, raised_by_staff_id, photo_url, client_uuid)
                  VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) RETURNING event_id', p_sch)
     INTO v USING p_ins, p_trip_id, p_type, p_severity, p_at, p_lat, p_lng, p_details, p_staff, p_photo, p_uuid;
  RETURN v;
END $$;

-- ---------------------------------------------------------------------
-- 6. The crew's trip
-- ---------------------------------------------------------------------
-- Check in on a trip: {client_uuid, trip_id, trip_date, client_at}.
-- -> {trip_id, check_in_at}. The first check-in time stays.
CREATE OR REPLACE FUNCTION transport_core.crew_check_in(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; v_at timestamptz;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'check_in');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  v_at := transport_core._crew_client_at(p_row);
  IF t.status NOT IN ('SCHEDULED', 'IN_PROGRESS') THEN
    RAISE EXCEPTION 'TRIP_CLOSED: Trip % is %.', t.schedule_code, lower(replace(t.status, '_', ' ')) USING ERRCODE = 'P0001';
  END IF;
  IF (v_at AT TIME ZONE 'Asia/Kolkata')::date <> t.trip_date THEN
    RAISE EXCEPTION 'NOT_TODAY: Trip % is on %.', t.schedule_code, to_char(t.trip_date, 'DD-MM-YYYY') USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('UPDATE %I.tr_trip_staff SET check_in_at = COALESCE(check_in_at, $3)
                   WHERE trip_id = $1 AND staff_id = $2 RETURNING check_in_at', t.sch)
     INTO v_at USING t.trip_id, c.staff_id, v_at;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'check_in', jsonb_build_object('trip_id', t.trip_id, 'check_in_at', v_at));
END $$;

-- Checklist answers: {client_uuid, trip_id, trip_date, client_at, phase
-- PRE_TRIP | POST_TRIP, items: [{item_id, result, remarks, photo_url}]}.
-- Pre-trip answers before the start, post-trip ones while the trip runs.
-- -> {trip_id, phase, saved, missing: [texts], failed: [texts]} (the
-- mandatory items still open). A failed mandatory pre-trip item is also an
-- event for the office.
CREATE OR REPLACE FUNCTION transport_core.crew_checklist_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; v_at timestamptz; v_phase text; n integer; v_gaps jsonb;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'checklist');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  v_at := transport_core._crew_client_at(p_row);
  v_phase := upper(COALESCE(p_row->>'phase', ''));
  IF v_phase = 'PRE_TRIP' AND t.status <> 'SCHEDULED' THEN
    RAISE EXCEPTION 'TRIP_STARTED: Trip % has %, so its pre-trip checklist is closed.', t.schedule_code,
      CASE t.status WHEN 'IN_PROGRESS' THEN 'started' ELSE lower(t.status) END USING ERRCODE = 'P0001';
  ELSIF v_phase = 'POST_TRIP' AND t.status <> 'IN_PROGRESS' THEN
    RAISE EXCEPTION 'TRIP_NOT_RUNNING: Trip % is not running, so its post-trip checklist is closed.', t.schedule_code USING ERRCODE = 'P0001';
  ELSIF v_phase NOT IN ('PRE_TRIP', 'POST_TRIP') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  n := transport_core._checklist_put(t.sch, t.trip_id, c.ins, c.staff_id, v_phase, p_row->'items', v_at);
  v_gaps := transport_core._checklist_gaps(t.sch, t.trip_id, c.ins, v_phase, t.direction);
  IF v_phase = 'PRE_TRIP' AND jsonb_array_length(v_gaps->'failed') > 0 THEN
    PERFORM transport_core._crew_event(t.sch, c.ins, t.trip_id, 'OTHER', 'WARNING', v_at, c.staff_id, NULL, NULL,
      jsonb_build_object('kind', 'CHECKLIST_FAILED', 'items', v_gaps->'failed'));
  END IF;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'checklist',
    jsonb_build_object('trip_id', t.trip_id, 'phase', v_phase, 'saved', n) || v_gaps);
END $$;

-- Start the trip (its driver): {client_uuid, trip_id, trip_date, client_at,
-- start_odometer_km, start_odometer_photo_url, latitude, longitude}.
-- On its day, from trip_start_early_min before the planned start; the
-- vehicle and the driver on no other running trip; the pre-trip checklist
-- answered with no mandatory item failed (when the school asks for it); the
-- reading (and its photo, when asked for) not below the vehicle's last one.
-- -> {trip_id, status, actual_start_at, start_odometer_km}.
CREATE OR REPLACE FUNCTION transport_core.crew_trip_start(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; st public.tr_settings; v_uuid uuid; v_seen jsonb; v_at timestamptz; v_km numeric; v_photo text;
  p record; v_gaps jsonb; v_other text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'trip_start');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  SELECT * INTO st FROM public.tr_settings s WHERE s.inst_id = c.ins;
  v_at := transport_core._crew_client_at(p_row);
  IF NOT 'DRIVER' = ANY (t.roles) THEN
    RAISE EXCEPTION 'NOT_DRIVER: Only the driver of trip % can start it.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  IF t.status = 'IN_PROGRESS' THEN
    RAISE EXCEPTION 'ALREADY_STARTED: Trip % was started at %.', t.schedule_code, transport_core._ist_hm(t.actual_start_at) USING ERRCODE = 'P0001';
  ELSIF t.status <> 'SCHEDULED' THEN
    RAISE EXCEPTION 'TRIP_CLOSED: Trip % is %.', t.schedule_code, lower(t.status) USING ERRCODE = 'P0001';
  END IF;
  IF (v_at AT TIME ZONE 'Asia/Kolkata')::date <> t.trip_date THEN
    RAISE EXCEPTION 'NOT_TODAY: Trip % is on %.', t.schedule_code, to_char(t.trip_date, 'DD-MM-YYYY') USING ERRCODE = 'P0001';
  END IF;
  IF v_at < t.planned_start_at - make_interval(mins => COALESCE(st.trip_start_early_min, 30)) THEN
    RAISE EXCEPTION 'TOO_EARLY: Trip % can be started from %.', t.schedule_code,
      transport_core._ist_hm(t.planned_start_at - make_interval(mins => COALESCE(st.trip_start_early_min, 30))) USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('SELECT s.schedule_code FROM %1$I.tr_trip o JOIN %1$I.tr_trip_schedule s ON s.schedule_id = o.schedule_id
                   WHERE o.vehicle_id = $1 AND o.status = ''IN_PROGRESS'' AND o.trip_id <> $2 LIMIT 1', t.sch)
     INTO v_other USING t.vehicle_id, t.trip_id;
  IF v_other IS NOT NULL THEN
    RAISE EXCEPTION 'VEHICLE_BUSY: % is still on trip %. End that trip first.', t.vehicle_code, v_other USING ERRCODE = 'P0001';
  END IF;
  EXECUTE format('SELECT s.schedule_code FROM %1$I.tr_trip o JOIN %1$I.tr_trip_schedule s ON s.schedule_id = o.schedule_id
                    JOIN %1$I.tr_trip_staff m ON m.trip_id = o.trip_id AND m.staff_id = $1
                   WHERE o.status = ''IN_PROGRESS'' AND o.trip_id <> $2 LIMIT 1', t.sch)
     INTO v_other USING c.staff_id, t.trip_id;
  IF v_other IS NOT NULL THEN
    RAISE EXCEPTION 'CREW_BUSY: You are still on trip %. End that trip first.', v_other USING ERRCODE = 'P0001';
  END IF;
  IF COALESCE(st.require_pre_trip_checklist, true) THEN
    v_gaps := transport_core._checklist_gaps(t.sch, t.trip_id, c.ins, 'PRE_TRIP', t.direction);
    IF jsonb_array_length(v_gaps->'failed') > 0 THEN
      RAISE EXCEPTION 'CHECKLIST_FAILED: % failed, so the trip cannot start. Call the transport office.',
        (SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(v_gaps->'failed') x) USING ERRCODE = 'P0001';
    END IF;
    IF jsonb_array_length(v_gaps->'missing') > 0 THEN
      RAISE EXCEPTION 'CHECKLIST_INCOMPLETE: Answer the pre-trip checklist first (%).',
        (SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(v_gaps->'missing') x) USING ERRCODE = 'P0001';
    END IF;
  END IF;
  v_km := transport_core._crew_num(p_row, 'start_odometer_km', 'The odometer reading');
  IF v_km IS NULL OR v_km <= 0 OR v_km >= 10000000 THEN
    RAISE EXCEPTION 'ODOMETER_REQUIRED: Enter the odometer reading.' USING ERRCODE = 'P0001';
  END IF;
  v_photo := transport_core._crew_photo(p_row->>'start_odometer_photo_url', c.ins);
  IF COALESCE(st.require_odometer_photo, true) AND v_photo IS NULL THEN
    RAISE EXCEPTION 'ODOMETER_PHOTO_REQUIRED: Take a photo of the odometer.' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO p FROM transport_core._crew_pos(p_row);
  EXECUTE format('UPDATE %I.tr_trip SET status = ''IN_PROGRESS'', actual_start_at = $2, start_source = ''APP'',
                         start_latitude = $3, start_longitude = $4, start_odometer_km = round($5, 1), start_odometer_photo_url = $6,
                         started_by_staff_id = $7, start_client_at = $8, status_changed_by_staff_id = $7
                   WHERE trip_id = $1', t.sch)
    USING t.trip_id, v_at, p.lat, p.lng, v_km, v_photo, c.staff_id, transport_core._crew_raw_at(p_row);
  EXECUTE format('UPDATE %I.tr_trip_staff SET check_in_at = COALESCE(check_in_at, $3) WHERE trip_id = $1 AND staff_id = $2', t.sch)
    USING t.trip_id, c.staff_id, v_at;
  PERFORM transport_core._crew_event(t.sch, c.ins, t.trip_id, 'TRIP_START', 'INFO', v_at, c.staff_id, p.lat, p.lng,
    jsonb_build_object('odometer_km', round(v_km, 1), 'source', 'APP'));
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'trip_start', jsonb_build_object(
    'trip_id', t.trip_id, 'status', 'IN_PROGRESS', 'actual_start_at', v_at, 'start_odometer_km', round(v_km, 1)));
EXCEPTION
  WHEN check_violation THEN
    RAISE EXCEPTION 'ODOMETER_INVALID: The odometer reading is not valid.' USING ERRCODE = 'P0001';
END $$;

-- Cancel (not started) or abort (running) a trip: {client_uuid, trip_id,
-- trip_date, client_at, status CANCELLED | ABORTED, status_reason_code,
-- remarks, latitude, longitude}. The driver or the supervisor; a reason and
-- what happened, both. The office sees it on Daily Trips; a breakdown or an
-- accident is also an urgent event. -> {trip_id, status}.
CREATE OR REPLACE FUNCTION transport_core.crew_trip_status(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; v_at timestamptz; v_new text; v_code text; v_rem text; p record;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'trip_status');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  v_at := transport_core._crew_client_at(p_row);
  IF NOT t.roles && ARRAY['DRIVER', 'SUPERVISOR'] THEN
    RAISE EXCEPTION 'NOT_DRIVER: Only the driver of trip % can cancel or stop it.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  v_new := upper(COALESCE(p_row->>'status', ''));
  IF v_new = 'CANCELLED' AND t.status <> 'SCHEDULED' THEN
    RAISE EXCEPTION 'TRIP_STARTED: Trip % is %, so it cannot be cancelled.%', t.schedule_code,
      CASE t.status WHEN 'IN_PROGRESS' THEN 'running' ELSE lower(t.status) END,
      CASE t.status WHEN 'IN_PROGRESS' THEN ' Stop it (abort) instead.' ELSE '' END USING ERRCODE = 'P0001';
  ELSIF v_new = 'ABORTED' AND t.status <> 'IN_PROGRESS' THEN
    RAISE EXCEPTION 'TRIP_NOT_RUNNING: Trip % is not running, so it cannot be stopped.', t.schedule_code USING ERRCODE = 'P0001';
  ELSIF v_new NOT IN ('CANCELLED', 'ABORTED') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  IF v_new = 'CANCELLED' AND t.trip_date < transport_core._today() THEN
    RAISE EXCEPTION 'TRIP_CLOSED: Trip % is of a past day.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  v_code := upper(NULLIF(btrim(COALESCE(p_row->>'status_reason_code', '')), ''));
  IF v_code IS NULL OR v_code NOT IN ('BREAKDOWN', 'ACCIDENT', 'NO_DRIVER', 'HOLIDAY', 'WEATHER', 'ROAD_BLOCK', 'STRIKE',
                                      'VEHICLE_UNAVAILABLE', 'MEDICAL', 'OTHER') THEN
    RAISE EXCEPTION 'REASON_REQUIRED: Choose the reason.' USING ERRCODE = 'P0001';
  END IF;
  v_rem := left(NULLIF(btrim(COALESCE(p_row->>'remarks', '')), ''), 500);
  IF v_rem IS NULL OR length(v_rem) < 3 THEN
    RAISE EXCEPTION 'REMARKS_REQUIRED: Write what happened.' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO p FROM transport_core._crew_pos(p_row);
  IF v_new = 'CANCELLED' THEN
    EXECUTE format('UPDATE %I.tr_trip SET status = ''CANCELLED'', status_reason_code = $2, cancel_reason = $3,
                           status_changed_by_staff_id = $4 WHERE trip_id = $1', t.sch)
      USING t.trip_id, v_code, v_rem, c.staff_id;
  ELSE
    EXECUTE format('UPDATE %I.tr_trip SET status = ''ABORTED'', status_reason_code = $2, cancel_reason = $3,
                           status_changed_by_staff_id = $4, ended_by_staff_id = $4,
                           actual_end_at = GREATEST($5, actual_start_at), end_source = ''APP'',
                           end_latitude = $6, end_longitude = $7, end_client_at = $8
                     WHERE trip_id = $1', t.sch)
      USING t.trip_id, v_code, v_rem, c.staff_id, v_at, p.lat, p.lng, transport_core._crew_raw_at(p_row);
  END IF;
  PERFORM transport_core._crew_event(t.sch, c.ins, t.trip_id,
    CASE v_code WHEN 'BREAKDOWN' THEN 'BREAKDOWN' WHEN 'ACCIDENT' THEN 'ACCIDENT' ELSE 'OTHER' END,
    CASE WHEN v_code IN ('BREAKDOWN', 'ACCIDENT') OR v_new = 'ABORTED' THEN 'CRITICAL' ELSE 'WARNING' END,
    v_at, c.staff_id, p.lat, p.lng, jsonb_build_object('status', v_new, 'reason_code', v_code, 'remarks', v_rem));
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'trip_status', jsonb_build_object('trip_id', t.trip_id, 'status', v_new));
END $$;

-- Before ending: what still stops the trip from closing.
-- {trip_id, trip_date} -> {trip_id, ok, problems: [{code, message, names}]}.
CREATE OR REPLACE FUNCTION transport_core.crew_close_check(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v jsonb;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  v := transport_core._crew_close_problems(t.sch, t.trip_id, c.ins, t.direction);
  RETURN jsonb_build_object('trip_id', t.trip_id, 'status', t.status, 'ok', jsonb_array_length(v) = 0, 'problems', v);
END $$;

-- End the trip (its driver): {client_uuid, trip_id, trip_date, client_at,
-- end_odometer_km, end_odometer_photo_url, latitude, longitude, checklist:
-- [post-trip answers]}. The answers are saved first; then nobody may still
-- be marked on the bus and the mandatory post-trip checks must be OK
-- (CLOSE_BLOCKED names them); the reading not below the start one, the trip
-- not over the km limit. The crew are checked out.
-- -> {trip_id, status, actual_end_at, end_odometer_km, running_km}.
CREATE OR REPLACE FUNCTION transport_core.crew_trip_end(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; st public.tr_settings; v_uuid uuid; v_seen jsonb; v_at timestamptz; v_km numeric; v_photo text;
  p record; v_probs jsonb; v_msg text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'trip_end');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  SELECT * INTO st FROM public.tr_settings s WHERE s.inst_id = c.ins;
  v_at := GREATEST(transport_core._crew_client_at(p_row), t.actual_start_at);
  IF NOT 'DRIVER' = ANY (t.roles) THEN
    RAISE EXCEPTION 'NOT_DRIVER: Only the driver of trip % can end it.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  IF t.status = 'COMPLETED' THEN
    RAISE EXCEPTION 'ALREADY_ENDED: Trip % has already ended.', t.schedule_code USING ERRCODE = 'P0001';
  ELSIF t.status <> 'IN_PROGRESS' THEN
    RAISE EXCEPTION 'TRIP_NOT_RUNNING: Trip % is not running.', t.schedule_code USING ERRCODE = 'P0001';
  END IF;
  PERFORM transport_core._checklist_put(t.sch, t.trip_id, c.ins, c.staff_id, 'POST_TRIP', p_row->'checklist', v_at);
  v_km := transport_core._crew_num(p_row, 'end_odometer_km', 'The odometer reading');
  IF v_km IS NULL OR v_km <= 0 OR v_km >= 10000000 THEN
    RAISE EXCEPTION 'ODOMETER_REQUIRED: Enter the odometer reading.' USING ERRCODE = 'P0001';
  END IF;
  v_km := round(v_km, 1);
  IF t.start_odometer_km IS NOT NULL AND v_km < t.start_odometer_km THEN
    RAISE EXCEPTION 'ODOMETER_END_BELOW_START: The reading cannot be below the start reading (% km).', t.start_odometer_km USING ERRCODE = 'P0001';
  END IF;
  -- as the trigger would, but before the close check, so a wrong reading is said first
  IF t.start_odometer_km IS NOT NULL AND v_km - t.start_odometer_km > COALESCE(st.max_trip_km, 150) THEN
    RAISE EXCEPTION 'ODOMETER_JUMP: % km for one trip is more than the limit of % km. Check the reading.',
      v_km - t.start_odometer_km, COALESCE(st.max_trip_km, 150) USING ERRCODE = 'P0001';
  END IF;
  v_photo := transport_core._crew_photo(p_row->>'end_odometer_photo_url', c.ins);
  IF COALESCE(st.require_odometer_photo, true) AND v_photo IS NULL THEN
    RAISE EXCEPTION 'ODOMETER_PHOTO_REQUIRED: Take a photo of the odometer.' USING ERRCODE = 'P0001';
  END IF;
  v_probs := transport_core._crew_close_problems(t.sch, t.trip_id, c.ins, t.direction);
  IF jsonb_array_length(v_probs) > 0 THEN
    SELECT string_agg(x->>'message' || ': ' || (SELECT string_agg(n, ', ') FROM jsonb_array_elements_text(x->'names') n), '. ')
      INTO v_msg FROM jsonb_array_elements(v_probs) x;
    RAISE EXCEPTION 'CLOSE_BLOCKED: %.', v_msg USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO p FROM transport_core._crew_pos(p_row);
  EXECUTE format('UPDATE %I.tr_trip SET status = ''COMPLETED'', actual_end_at = $2, end_source = ''APP'',
                         end_latitude = $3, end_longitude = $4, end_odometer_km = $5, end_odometer_photo_url = $6,
                         ended_by_staff_id = $7, end_client_at = $8, status_changed_by_staff_id = $7
                   WHERE trip_id = $1', t.sch)
    USING t.trip_id, v_at, p.lat, p.lng, v_km, v_photo, c.staff_id, transport_core._crew_raw_at(p_row);
  EXECUTE format('UPDATE %I.tr_trip_staff SET check_out_at = COALESCE(check_out_at, $2) WHERE trip_id = $1', t.sch)
    USING t.trip_id, v_at;
  PERFORM transport_core._crew_event(t.sch, c.ins, t.trip_id, 'TRIP_END', 'INFO', v_at, c.staff_id, p.lat, p.lng,
    jsonb_build_object('odometer_km', v_km, 'running_km', v_km - t.start_odometer_km, 'source', 'APP'));
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'trip_end', jsonb_build_object(
    'trip_id', t.trip_id, 'status', 'COMPLETED', 'actual_end_at', v_at, 'end_odometer_km', v_km,
    'running_km', v_km - t.start_odometer_km));
EXCEPTION
  WHEN check_violation THEN
    RAISE EXCEPTION 'ODOMETER_INVALID: The odometer reading is not valid.' USING ERRCODE = 'P0001';
END $$;

-- ---------------------------------------------------------------------
-- 7. Expenses and events
-- ---------------------------------------------------------------------
-- One expense row as the app shows it.
CREATE OR REPLACE FUNCTION transport_core._crew_expense_json(p_sch text, p_id bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v jsonb;
BEGIN
  EXECUTE format('SELECT jsonb_build_object(''expense_id'', e.expense_id, ''client_uuid'', e.client_uuid, ''trip_id'', e.trip_id,
                    ''vehicle_id'', e.vehicle_id, ''vehicle_code'', v.vehicle_code, ''expense_date'', e.expense_date,
                    ''expense_type'', e.expense_type, ''amount'', e.amount, ''payment_mode'', e.payment_mode, ''bill_no'', e.bill_no,
                    ''bill_photo_url'', e.bill_photo_url, ''remarks'', e.remarks, ''approval_status'', e.approval_status,
                    ''approver_remarks'', e.approver_remarks, ''approved_at'', e.approved_at, ''created_at'', e.created_at)
                    FROM %I.tr_trip_expense e JOIN public.tr_vehicle v ON v.vehicle_id = e.vehicle_id
                   WHERE e.expense_id = $1', p_sch) INTO v USING p_id;
  RETURN v;
END $$;

-- A crew member's expense: {client_uuid, trip_id + trip_date | vehicle_id,
-- expense_date, expense_type, amount, payment_mode, bill_no, bill_photo_url,
-- remarks, latitude, longitude, client_at}. Of a trip of theirs (its vehicle
-- and day), or of one of the school's vehicles in service; at most 30 days
-- back. OTHER needs remarks. Approved at once when the school's auto-approve
-- limit covers it; otherwise PENDING for the office. -> the expense.
CREATE OR REPLACE FUNCTION transport_core.crew_expense_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; v_sch text; v_trip bigint; v_veh bigint; v_date date; v_type text;
  v_amt numeric; v_mode text; v_rem text; v_photo text; v_limit numeric; v_id bigint; v_status text; p record; v_vst text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'expense');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  IF NULLIF(p_row->>'trip_id', '') IS NOT NULL THEN
    SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
    v_trip := t.trip_id; v_veh := t.vehicle_id; v_date := t.trip_date;
  ELSE
    BEGIN
      v_veh := NULLIF(p_row->>'vehicle_id', '')::bigint;
      v_date := NULLIF(p_row->>'expense_date', '')::date;
    EXCEPTION WHEN OTHERS THEN v_veh := NULL;
    END;
    SELECT v.status INTO v_vst FROM public.tr_vehicle v WHERE v.vehicle_id = v_veh AND v.inst_id = c.ins;
    IF v_vst IS NULL OR v_vst IN ('SOLD', 'SCRAPPED') THEN
      RAISE EXCEPTION 'VEHICLE_REQUIRED: Choose the vehicle.' USING ERRCODE = 'P0001';
    END IF;
  END IF;
  IF v_date IS NULL OR v_date > transport_core._today() OR v_date < transport_core._today() - 30 THEN
    RAISE EXCEPTION 'BAD_DATE: The date must be within the last 30 days.' USING ERRCODE = 'P0001';
  END IF;
  v_sch := transport_core._date_year(c.ins::integer, v_date);
  IF to_regclass(format('%I.tr_trip_expense', v_sch)) IS NULL THEN
    RAISE EXCEPTION 'BAD_DATE: Expenses cannot be added for that year.' USING ERRCODE = 'P0001';
  END IF;
  v_type := upper(btrim(COALESCE(p_row->>'expense_type', '')));
  IF v_type NOT IN ('TOLL', 'PARKING', 'PUNCTURE', 'WASH', 'MINOR_REPAIR', 'FOOD_ALLOWANCE', 'POLICE_CHALLAN', 'OTHER') THEN
    RAISE EXCEPTION 'TYPE_REQUIRED: Choose what the expense is for.' USING ERRCODE = 'P0001';
  END IF;
  v_amt := transport_core._crew_num(p_row, 'amount', 'The amount');
  IF v_amt IS NULL OR v_amt <= 0 OR v_amt > 100000 THEN
    RAISE EXCEPTION 'BAD_AMOUNT: Enter the amount (up to 1,00,000).' USING ERRCODE = 'P0001';
  END IF;
  v_amt := round(v_amt, 2);
  v_mode := upper(NULLIF(btrim(COALESCE(p_row->>'payment_mode', '')), ''));
  IF v_mode IS NOT NULL AND v_mode NOT IN ('CASH', 'FASTAG', 'UPI', 'CARD', 'CREDIT') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Choose how it was paid.' USING ERRCODE = 'P0001';
  END IF;
  v_rem := left(NULLIF(btrim(COALESCE(p_row->>'remarks', '')), ''), 500);
  IF v_type = 'OTHER' AND v_rem IS NULL THEN
    RAISE EXCEPTION 'REMARKS_REQUIRED: Write what the expense was for.' USING ERRCODE = 'P0001';
  END IF;
  v_photo := transport_core._crew_photo(p_row->>'bill_photo_url', c.ins);
  SELECT s.expense_auto_approve_limit INTO v_limit FROM public.tr_settings s WHERE s.inst_id = c.ins;
  v_status := CASE WHEN COALESCE(v_limit, 0) > 0 AND v_amt <= v_limit THEN 'APPROVED' ELSE 'PENDING' END;
  SELECT * INTO p FROM transport_core._crew_pos(p_row);
  EXECUTE format('INSERT INTO %I.tr_trip_expense (inst_id, trip_id, vehicle_id, expense_date, expense_type, amount, payment_mode,
                    bill_no, bill_photo_url, remarks, latitude, longitude, entered_by_staff_id, approval_status, approved_at,
                    approver_remarks, client_uuid, client_at)
                  VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14,
                          CASE WHEN $14 = ''APPROVED'' THEN now() END,
                          CASE WHEN $14 = ''APPROVED'' THEN ''Approved at once: within the school''''s limit.'' END, $15, $16)
                  RETURNING expense_id', v_sch)
     INTO v_id
    USING c.ins, v_trip, v_veh, v_date, v_type, v_amt, v_mode, left(NULLIF(btrim(COALESCE(p_row->>'bill_no', '')), ''), 40),
          v_photo, v_rem, p.lat, p.lng, c.staff_id, v_status, v_uuid, transport_core._crew_client_at(p_row);
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'expense', transport_core._crew_expense_json(v_sch, v_id));
END $$;

-- The year schema of a day, or NULL where no year with transport covers it.
CREATE OR REPLACE FUNCTION transport_core._year_of_day(p_ins bigint, p_date date)
RETURNS text LANGUAGE plpgsql STABLE AS $$
BEGIN
  RETURN transport_core._date_year(p_ins::integer, p_date);
EXCEPTION WHEN OTHERS THEN
  RETURN NULL;
END $$;

-- The crew member's own expenses from p_from to p_to (at most 92 days;
-- default the last 31), newest first: {expenses: [...]}.
CREATE OR REPLACE FUNCTION transport_core.crew_expenses(p_token text, p_from date, p_to date)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_to date := COALESCE(p_to, transport_core._today()); v_from date; s text; v jsonb; v_out jsonb := '[]';
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_from := GREATEST(COALESCE(p_from, v_to - 30), v_to - 92);
  FOR s IN SELECT DISTINCT y.sch FROM (VALUES (v_from), (v_to)) d(dt),
                  LATERAL (SELECT transport_core._year_of_day(c.ins, d.dt) AS sch) y WHERE y.sch IS NOT NULL LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_trip_expense', s)) IS NULL;
    EXECUTE format('SELECT COALESCE(jsonb_agg(transport_core._crew_expense_json(%1$L, e.expense_id)
                                              ORDER BY e.expense_date DESC, e.expense_id DESC), ''[]''::jsonb)
                      FROM %1$I.tr_trip_expense e
                     WHERE e.entered_by_staff_id = $1 AND e.expense_date BETWEEN $2 AND $3', s)
       INTO v USING c.staff_id, v_from, v_to;
    v_out := v_out || v;
  END LOOP;
  RETURN jsonb_build_object('from', v_from, 'to', v_to, 'expenses', v_out);
END $$;

-- SOS, breakdown, accident or another event on a trip of theirs that is
-- not over: {client_uuid, trip_id, trip_date, client_at, event_type SOS |
-- BREAKDOWN | ACCIDENT | OTHER, remarks, latitude, longitude, photo_url}.
-- OTHER needs remarks. -> {event_id, incharge_mobile} (the number to call).
CREATE OR REPLACE FUNCTION transport_core.crew_event_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; t record; v_uuid uuid; v_seen jsonb; v_at timestamptz; v_type text; v_rem text; v_id bigint; p record; v_tel text;
BEGIN
  SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  v_uuid := transport_core._crew_uuid(p_row);
  v_seen := transport_core._crew_seen(v_uuid, c.staff_id, 'event');
  IF v_seen IS NOT NULL THEN RETURN v_seen; END IF;
  SELECT * INTO t FROM transport_core._crew_trip(c.staff_id, c.ins, p_row);
  v_at := transport_core._crew_client_at(p_row);
  v_type := upper(btrim(COALESCE(p_row->>'event_type', '')));
  IF v_type NOT IN ('SOS', 'BREAKDOWN', 'ACCIDENT', 'OTHER') THEN
    RAISE EXCEPTION 'BAD_REQUEST: Update the app and try again.' USING ERRCODE = 'P0001';
  END IF;
  -- SOS, a breakdown or an accident at any time of the day; another event only while the trip is on
  IF v_type = 'OTHER' AND t.status NOT IN ('SCHEDULED', 'IN_PROGRESS') THEN
    RAISE EXCEPTION 'TRIP_CLOSED: Trip % is %.', t.schedule_code, lower(t.status) USING ERRCODE = 'P0001';
  END IF;
  v_rem := left(NULLIF(btrim(COALESCE(p_row->>'remarks', '')), ''), 500);
  IF v_type = 'OTHER' AND v_rem IS NULL THEN
    RAISE EXCEPTION 'REMARKS_REQUIRED: Write what happened.' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO p FROM transport_core._crew_pos(p_row);
  v_id := transport_core._crew_event(t.sch, c.ins, t.trip_id, v_type,
    CASE WHEN v_type = 'OTHER' THEN 'WARNING' ELSE 'CRITICAL' END, v_at, c.staff_id, p.lat, p.lng,
    jsonb_build_object('remarks', v_rem, 'source', 'APP'), transport_core._crew_photo(p_row->>'photo_url', c.ins), v_uuid);
  SELECT s.transport_incharge_mobile INTO v_tel FROM public.tr_settings s WHERE s.inst_id = c.ins;
  RETURN transport_core._crew_done(v_uuid, c.staff_id, 'event', jsonb_build_object('event_id', v_id, 'incharge_mobile', v_tel));
END $$;

-- ---------------------------------------------------------------------
-- 8. Photo upload paths (Edge Function crew-upload, service_role only)
-- ---------------------------------------------------------------------
-- Where a crew photo goes in the bucket transport-crew:
-- <school>/<yyyy-mm>/<kind>/<photo_uuid>.jpg. kind: odometer, bill, service,
-- checklist, event. The same photo always gets the same path, so a retried
-- upload replaces itself. -> {status: OK, path} or {status: SESSION_REVOKED
-- | BAD_REQUEST}.
CREATE OR REPLACE FUNCTION public.crew_upload_path(p_token text, p_kind text, p_photo_uuid text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_uuid uuid; v_kind text := lower(btrim(COALESCE(p_kind, '')));
BEGIN
  BEGIN
    SELECT * INTO c FROM transport_core._crew_ctx(p_token);
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('status', 'SESSION_REVOKED');
  END;
  BEGIN
    v_uuid := p_photo_uuid::uuid;
  EXCEPTION WHEN OTHERS THEN v_uuid := NULL;
  END;
  IF v_uuid IS NULL OR v_kind NOT IN ('odometer', 'bill', 'checklist', 'event', 'service') THEN
    RETURN jsonb_build_object('status', 'BAD_REQUEST');
  END IF;
  RETURN jsonb_build_object('status', 'OK',
    'path', format('%s/%s/%s/%s.jpg', c.ins, to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM'), v_kind, v_uuid));
END $$;

-- ---------------------------------------------------------------------
-- 9. Desktop
-- ---------------------------------------------------------------------
-- Whether a trip of this year schema answered the checklist item (Transport
-- Setup deletes an item no trip answered; remove() switches the others off).
CREATE OR REPLACE FUNCTION transport_core._checklist_used(p_sch text, p_item bigint)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v boolean;
BEGIN
  IF to_regclass(format('%I.tr_trip_checklist', p_sch)) IS NULL THEN RETURN false; END IF;
  EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I.tr_trip_checklist a WHERE a.item_id = $1)', p_sch) INTO v USING p_item;
  RETURN v;
END $$;

-- Daily Trips: the office has seen an urgent event of a trip (SOS,
-- breakdown, ... in the trip's alerts): {trip_date, event_id}. Returns the
-- time it was acknowledged (the first one stays).
CREATE OR REPLACE FUNCTION transport_core.trip_alert_ack(p_token text, p_row jsonb)
RETURNS timestamptz LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_sch text; v_at timestamptz; v_date date; v_id bigint;
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Daily Trips']);
  BEGIN
    v_date := NULLIF(p_row->>'trip_date', '')::date;
    v_id := NULLIF(p_row->>'event_id', '')::bigint;
  EXCEPTION WHEN OTHERS THEN v_id := NULL;
  END;
  IF v_date IS NULL OR v_id IS NULL THEN RAISE EXCEPTION 'Choose the alert.'; END IF;
  v_sch := transport_core._date_year(c.ins, v_date);
  EXECUTE format('UPDATE %I.tr_trip_event e SET acknowledged_by = COALESCE(e.acknowledged_by, $3), acknowledged_at = COALESCE(e.acknowledged_at, now())
                   WHERE e.event_id = $1 AND e.inst_id = $2 RETURNING e.acknowledged_at', v_sch)
     INTO v_at USING v_id, c.ins, c.usr;
  IF v_at IS NULL THEN RAISE EXCEPTION 'The alert was not found. Refresh and try again.'; END IF;
  RETURN v_at;
END $$;

-- ---------------------------------------------------------------------
-- 10. Public wrappers and the request gate
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tr_trip_alert_ack(p_token text, p_row jsonb)
RETURNS timestamptz LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.trip_alert_ack(p_token, p_row) $$;
REVOKE ALL ON FUNCTION public.tr_trip_alert_ack(text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_trip_alert_ack(text, jsonb) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.tr_crew_check_in(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_check_in(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_checklist_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_checklist_save(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_trip_start(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_trip_start(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_trip_status(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_trip_status(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_close_check(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_close_check(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_trip_end(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_trip_end(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_expense_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_expense_save(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_expenses(p_token text, p_from date, p_to date)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_expenses(p_token, p_from, p_to) $$;

CREATE OR REPLACE FUNCTION public.tr_crew_event_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.crew_event_save(p_token, p_row) $$;

REVOKE ALL ON FUNCTION public.tr_crew_check_in(text, jsonb), public.tr_crew_checklist_save(text, jsonb),
                       public.tr_crew_trip_start(text, jsonb), public.tr_crew_trip_status(text, jsonb),
                       public.tr_crew_close_check(text, jsonb), public.tr_crew_trip_end(text, jsonb),
                       public.tr_crew_expense_save(text, jsonb), public.tr_crew_expenses(text, date, date),
                       public.tr_crew_event_save(text, jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_crew_check_in(text, jsonb), public.tr_crew_checklist_save(text, jsonb),
                          public.tr_crew_trip_start(text, jsonb), public.tr_crew_trip_status(text, jsonb),
                          public.tr_crew_close_check(text, jsonb), public.tr_crew_trip_end(text, jsonb),
                          public.tr_crew_expense_save(text, jsonb), public.tr_crew_expenses(text, date, date),
                          public.tr_crew_event_save(text, jsonb)
  TO anon, authenticated;

REVOKE ALL ON FUNCTION public.crew_upload_path(text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.crew_upload_path(text, text, text) TO service_role;

-- The crew app has no staff or parent session; each tr_crew_* function
-- checks the crew token itself (transport_33, section 7).
SELECT transport_core._gate_open(ARRAY['tr_crew_check_in', 'tr_crew_checklist_save', 'tr_crew_trip_start', 'tr_crew_trip_status',
                                       'tr_crew_close_check', 'tr_crew_trip_end', 'tr_crew_expense_save', 'tr_crew_expenses',
                                       'tr_crew_event_save']);

-- As at the end of files 02 and 33.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

COMMIT;
