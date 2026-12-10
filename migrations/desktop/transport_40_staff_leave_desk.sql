-- =====================================================================
--  SCHOOL TRANSPORT - the leave of the drivers, attenders and conductors
--  in Daily Trips: its Staff Leave tab, after Day-wise Exceptions
--
--  A crew member applies on the crew app (transport_37); the office
--  approves or rejects it here or in Crew Requests, then gives the trips
--  that still have them another crew in Daily Trips (the trips made later
--  leave them out, and Daily Trips refuses a crew member on leave). The
--  office can also enter leave for a crew member who phoned (approved as it
--  is made, as transport_37 has it for the office's records), and take back
--  an approved leave that is not over, with why.
--
--    tr_staff_leave_list(token, row)  {status WAITING (applied, the
--        default) | APPROVED (approved, not over) | ALL (from .. to,
--        default 30 days back to 60 ahead)} -> {today, status, from, to,
--        counts: {waiting, approved}, rows, staff}
--        rows: [{id, day (the key and the year for the decision), staff_id,
--        staff_name, staff_code, staff_type, mobile, from_date, to_date,
--        days, half_day, leave_type, reason, status, applied_at, by_app,
--        decided_by_name, decided_at, decision_remarks, trips}]; trips: the
--        trips already made, today or later and not started, that still have
--        the crew member on those days (_leave_trips).
--        staff: the crew who can take leave (active or on leave), for Add Leave.
--    tr_staff_leave_save(token, row)  {staff_id, from_date, to_date,
--        leave_type, half_day, reason}: the rules of the crew app's
--        (transport_37 crew_leave_save) -> {id, day, status, trips}
--    tr_crew_request_decide (transport_37): a LEAVE is decided from Daily
--        Trips too, and an APPROVED one can be CANCELLED (taken back).
--
--  The menus: Daily Trips or Crew Requests.
--
--  Safe to run again.
-- =====================================================================
BEGIN;

-- The trips already made from today (or [p_from] when later) to [p_to],
-- not started, that have [p_staff] on their crew: [{trip_id, trip_date,
-- schedule_code, direction, duty_role, vehicle_code, planned_start_at}].
CREATE OR REPLACE FUNCTION transport_core._leave_trips(p_sch text, p_staff bigint, p_from date, p_to date)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE v jsonb;
BEGIN
  EXECUTE format($q$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('trip_id', t.trip_id, 'trip_date', t.trip_date, 'schedule_code', s.schedule_code,
             'direction', t.direction, 'duty_role', m.duty_role, 'vehicle_code', v.vehicle_code, 'planned_start_at', t.planned_start_at)
             ORDER BY t.trip_date, t.planned_start_at, t.trip_id), '[]'::jsonb)
      FROM %1$I.tr_trip t
      JOIN %1$I.tr_trip_staff m ON m.trip_id = t.trip_id AND m.staff_id = $1
      JOIN %1$I.tr_trip_schedule s ON s.schedule_id = t.schedule_id
      JOIN public.tr_vehicle v ON v.vehicle_id = t.vehicle_id
     WHERE t.trip_date BETWEEN GREATEST($2, transport_core._today()) AND $3 AND t.status = 'SCHEDULED' $q$, p_sch)
    INTO v USING p_staff, p_from, p_to;
  RETURN v;
END $$;

CREATE OR REPLACE FUNCTION transport_core.staff_leave_list(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; v_today date := transport_core._today(); v_status text; v_from date; v_to date; v_years text[]; s text; d date;
  v_rows jsonb := '[]'; v_part jsonb; n_wait bigint := 0; n_appr bigint := 0; v_n bigint; v_m bigint;
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Daily Trips', 'Crew Requests']);
  v_status := upper(COALESCE(NULLIF(btrim(p_row->>'status'), ''), 'WAITING'));
  IF v_status NOT IN ('WAITING', 'APPROVED', 'ALL') THEN RAISE EXCEPTION 'Choose which leave to list.'; END IF;
  BEGIN
    v_from := COALESCE(NULLIF(btrim(p_row->>'from'), '')::date, v_today - 30);
    v_to := COALESCE(NULLIF(btrim(p_row->>'to'), '')::date, v_today + 60);
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'A date is not valid.';
  END;
  IF v_to < v_from THEN RAISE EXCEPTION 'The last day is before the first.'; END IF;
  -- today's year and the next (as the crew's requests), and those of the days asked for
  v_years := transport_core._crew_years(c.ins::bigint);
  FOREACH d IN ARRAY ARRAY[v_from, v_to] LOOP
    BEGIN
      s := transport_core._date_year(c.ins, d);
      IF NOT s = ANY (v_years) THEN v_years := v_years || s; END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END LOOP;

  FOREACH s IN ARRAY v_years LOOP
    CONTINUE WHEN to_regclass(format('%I.tr_staff_leave', s)) IS NULL;
    EXECUTE format('SELECT count(*) FILTER (WHERE status = ''APPLIED''), count(*) FILTER (WHERE status = ''APPROVED'' AND to_date >= $2)
                      FROM %I.tr_staff_leave WHERE inst_id = $1', s) INTO v_n, v_m USING c.ins, v_today;
    n_wait := n_wait + v_n;
    n_appr := n_appr + v_m;
    EXECUTE format($q$
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', l.staff_leave_id, 'day', l.from_date, 'staff_id', l.staff_id, 'staff_name', f.full_name,
               'staff_code', f.staff_code, 'staff_type', f.staff_type, 'mobile', f.mobile,
               'from_date', l.from_date, 'to_date', l.to_date,
               'days', CASE WHEN l.half_day THEN 0.5 ELSE l.to_date - l.from_date + 1 END,
               'half_day', l.half_day, 'leave_type', l.leave_type, 'reason', l.reason, 'status', l.status,
               'applied_at', l.created_at, 'by_app', l.applied_by_staff_id IS NOT NULL,
               'decided_by_name', transport_core._user_name(l.decided_by), 'decided_at', l.decided_at,
               'decision_remarks', l.decision_remarks,
               'trips', CASE WHEN l.status IN ('APPLIED', 'APPROVED')
                             THEN transport_core._leave_trips(%1$L, l.staff_id, l.from_date, l.to_date) ELSE '[]'::jsonb END)
             ORDER BY l.status <> 'APPLIED', l.from_date, f.full_name, l.staff_leave_id), '[]'::jsonb)
        FROM %1$I.tr_staff_leave l JOIN public.tr_staff f ON f.staff_id = l.staff_id
       WHERE l.inst_id = $1
         AND CASE $2 WHEN 'WAITING'  THEN l.status = 'APPLIED'
                     WHEN 'APPROVED' THEN l.status = 'APPROVED' AND l.to_date >= $3
                     ELSE l.from_date <= $5 AND l.to_date >= $4 END $q$, s)
      INTO v_part USING c.ins, v_status, v_today, v_from, v_to;
    v_rows := v_rows || v_part;
  END LOOP;

  RETURN jsonb_build_object('today', v_today, 'status', v_status, 'from', v_from, 'to', v_to,
    'counts', jsonb_build_object('waiting', n_wait, 'approved', n_appr),
    'rows', v_rows,
    'staff', COALESCE((SELECT jsonb_agg(jsonb_build_object('staff_id', f.staff_id, 'full_name', f.full_name,
                                'staff_code', f.staff_code, 'staff_type', f.staff_type) ORDER BY f.full_name, f.staff_id)
                         FROM public.tr_staff f WHERE f.inst_id = c.ins AND f.status IN ('ACTIVE', 'ON_LEAVE')), '[]'::jsonb));
END $$;

-- The office enters leave for a crew member (who phoned, ...): approved as
-- it is made. The crew app's rules: from 30 days back to 6 months ahead, 60
-- days at most, in one academic year, a half day is one day, the kind and
-- why, not over leave applied for or approved.
CREATE OR REPLACE FUNCTION transport_core.staff_leave_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public', 'extensions' AS $$
DECLARE c record; f record; v_staff bigint; v_from date; v_to date; v_type text; v_half boolean; v_reason text;
  v_sch text; v_sch_to text; v_other text; v_id bigint; v_today date := transport_core._today();
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Daily Trips', 'Crew Requests']);
  BEGIN
    v_staff := NULLIF(btrim(p_row->>'staff_id'), '')::bigint;
  EXCEPTION WHEN OTHERS THEN v_staff := NULL;
  END;
  SELECT x.staff_id, x.full_name, x.status INTO f FROM public.tr_staff x WHERE x.staff_id = v_staff AND x.inst_id = c.ins;
  IF f.staff_id IS NULL THEN RAISE EXCEPTION 'Choose the staff member.'; END IF;
  IF f.status NOT IN ('ACTIVE', 'ON_LEAVE') THEN
    RAISE EXCEPTION '% is % and cannot take leave.', f.full_name, lower(f.status);
  END IF;
  BEGIN
    v_from := NULLIF(btrim(p_row->>'from_date'), '')::date;
    v_to := COALESCE(NULLIF(btrim(p_row->>'to_date'), '')::date, v_from);
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'A date is not valid.';
  END;
  IF v_from IS NULL THEN RAISE EXCEPTION 'Choose the days of leave.'; END IF;
  IF v_to < v_from THEN RAISE EXCEPTION 'The last day is before the first.'; END IF;
  IF v_from < v_today - 30 OR v_to > v_today + 180 THEN
    RAISE EXCEPTION 'Leave can be from 30 days back to 6 months ahead.';
  END IF;
  IF v_to - v_from >= 60 THEN RAISE EXCEPTION 'Enter at most 60 days at a time.'; END IF;
  v_type := upper(COALESCE(transport_core._crew_text(p_row, 'leave_type', 12), ''));
  IF v_type NOT IN ('CASUAL', 'SICK', 'EARNED', 'EMERGENCY', 'OTHER') THEN RAISE EXCEPTION 'Choose the kind of leave.'; END IF;
  v_half := transport_core._crew_bool(p_row, 'half_day', false);
  IF v_half AND v_to <> v_from THEN RAISE EXCEPTION 'A half day is one day.'; END IF;
  v_reason := transport_core._crew_text(p_row, 'reason', 500);
  IF v_reason IS NULL THEN RAISE EXCEPTION 'Write why.'; END IF;
  BEGIN
    v_sch := transport_core._date_year(c.ins, v_from);
    v_sch_to := transport_core._date_year(c.ins, v_to);
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'No academic year of the school covers those days.';
  END;
  IF v_sch_to <> v_sch THEN RAISE EXCEPTION 'The academic year ends in between. Enter each year separately.'; END IF;
  EXECUTE format('SELECT to_char(l.from_date, ''DD-MM-YYYY'') FROM %I.tr_staff_leave l
                   WHERE l.staff_id = $1 AND l.status IN (''APPLIED'', ''APPROVED'') AND l.from_date <= $3 AND l.to_date >= $2
                   ORDER BY l.from_date LIMIT 1', v_sch) INTO v_other USING f.staff_id, v_from, v_to;
  IF v_other IS NOT NULL THEN
    RAISE EXCEPTION '% already has leave from % (applied or approved). Decide that one, or choose other days.', f.full_name, v_other;
  END IF;
  EXECUTE format('INSERT INTO %I.tr_staff_leave (inst_id, staff_id, from_date, to_date, reason, status, leave_type, half_day,
                                                  decided_by, decided_at, created_by, updated_by)
                  VALUES ($1, $2, $3, $4, $5, ''APPROVED'', $6, $7, $8, now(), $8, $8) RETURNING staff_leave_id', v_sch)
     INTO v_id USING c.ins, f.staff_id, v_from, v_to, v_reason, v_type, v_half, c.usr;
  RETURN jsonb_build_object('id', v_id, 'day', v_from, 'status', 'APPROVED',
                            'trips', transport_core._leave_trips(v_sch, f.staff_id, v_from, v_to));
END $$;

-- ---------------------------------------------------------------------
-- Public wrappers (desktop: the staff session, as every desktop call)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tr_staff_leave_list(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.staff_leave_list(p_token, p_row) $$;

CREATE OR REPLACE FUNCTION public.tr_staff_leave_save(p_token text, p_row jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.staff_leave_save(p_token, p_row) $$;

REVOKE ALL ON FUNCTION public.tr_staff_leave_list(text, jsonb), public.tr_staff_leave_save(text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_staff_leave_list(text, jsonb), public.tr_staff_leave_save(text, jsonb) TO anon, authenticated;

-- As at the end of files 02 and 33 to 39.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

COMMIT;
