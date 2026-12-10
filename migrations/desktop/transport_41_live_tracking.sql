-- =====================================================================
--  SCHOOL TRANSPORT - Live Tracking (the office sees every bus on a map)
--
--  A read for the desktop's Live Tracking screen: each active vehicle of
--  the school with its latest position (public tr_vehicle_live, filled by
--  the GPS feed / crew phone), today's trip if one is running, and a state:
--    MOVING   a position in the last 10 minutes, speed >= 3 km/h
--    STOPPED  a position in the last 10 minutes, slower than that
--    OFFLINE  no position, or the last one is over 10 minutes old
--  The parent bus map treats a position as live for the same 10 minutes.
--
--    transport_core.vehicle_live(token) -> {now, offline_after_min,
--      vehicles: [{vehicle_id, code, registration_no, type, tracking_mode,
--        lat, lon, speed_kmph, heading_deg, recorded_at, trip_id,
--        schedule_name, direction, route_name, state}]}
--    public.tr_vehicle_live(token)   the app's door (staff session; the
--                                    role needs the Live Tracking menu)
--
--  Safe to run again.
-- =====================================================================

-- The school's map tile key (MapTiler) for the Live Tracking map. Kept in the
-- DB, not in the app binary: the Windows release ships no config.json and bakes
-- in nothing, so the key the app draws tiles with rides down with this read.
-- Empty -> the app falls back to plain OpenStreetMap tiles.
ALTER TABLE public.tr_settings ADD COLUMN IF NOT EXISTS map_tile_key TEXT;

CREATE OR REPLACE FUNCTION transport_core.vehicle_live(p_token text)
RETURNS jsonb LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public' AS $$
DECLARE c record; v_ysch text; v_today date; v jsonb; v_mapkey text;
BEGIN
  SELECT * INTO c FROM transport_core._ctx(p_token, ARRAY['Live Tracking']);
  v_ysch := transport_core._year(c.ysch, c.yr);
  v_today := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  SELECT NULLIF(btrim(map_tile_key), '') INTO v_mapkey FROM public.tr_settings WHERE inst_id = c.ins;
  EXECUTE format($q$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
             'vehicle_id', v.vehicle_id, 'code', v.vehicle_code, 'registration_no', v.registration_no,
             'type', v.vehicle_type, 'tracking_mode', v.tracking_mode,
             'lat', l.latitude, 'lon', l.longitude, 'speed_kmph', l.speed_kmph, 'heading_deg', l.heading_deg,
             'recorded_at', l.recorded_at,
             'trip_id', t.trip_id, 'schedule_name', sc.schedule_name, 'direction', sc.direction, 'route_name', r.route_name,
             'state', CASE
                        WHEN l.recorded_at IS NULL OR l.recorded_at < $1 - interval '10 minutes' THEN 'OFFLINE'
                        WHEN COALESCE(l.speed_kmph, 0) < 3 THEN 'STOPPED'
                        ELSE 'MOVING' END)
             ORDER BY (l.recorded_at IS NOT NULL AND l.recorded_at >= $1 - interval '10 minutes') DESC,
                      l.recorded_at DESC NULLS LAST, v.vehicle_code), '[]'::jsonb)
      FROM public.tr_vehicle v
      LEFT JOIN %1$I.tr_vehicle_live l ON l.vehicle_id = v.vehicle_id
      LEFT JOIN LATERAL (
        SELECT tt.trip_id, tt.schedule_id FROM %1$I.tr_trip tt
         WHERE tt.vehicle_id = v.vehicle_id AND tt.trip_date = $2 AND tt.status = 'IN_PROGRESS'
         ORDER BY tt.planned_start_at DESC LIMIT 1
      ) t ON true
      LEFT JOIN %1$I.tr_trip_schedule sc ON sc.schedule_id = t.schedule_id
      LEFT JOIN public.tr_route r ON r.route_id = sc.route_id AND r.inst_id = v.inst_id
     WHERE v.inst_id = $3 AND v.status = 'ACTIVE'$q$, v_ysch)
    INTO v USING now(), v_today, c.ins;
  RETURN jsonb_build_object('now', now(), 'offline_after_min', 10, 'map_key', v_mapkey, 'vehicles', v);
END $$;

-- The app's door: a staff session, the role needs the Live Tracking menu.
CREATE OR REPLACE FUNCTION public.tr_vehicle_live(p_token text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT transport_core.vehicle_live(p_token) $$;

REVOKE ALL ON FUNCTION public.tr_vehicle_live(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tr_vehicle_live(text) TO anon, authenticated;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA transport_core FROM PUBLIC, anon, authenticated;

-- The Live Tracking menu for Admin roles that already have a saved menu
-- list (as transport_38 does for Crew Requests); a role with no saved list
-- gets the default menus already. Runs once; safe to run again.
INSERT INTO public.rolemenuaccess (ins_id, ur_id, menulabel, createdby)
SELECT r.ins_id, r.ur_id, 'Live Tracking', 'TRANSPORT SETUP'
  FROM (SELECT DISTINCT a.ins_id, a.ur_id
          FROM public.rolemenuaccess a
         WHERE a.activestatus = 1
           AND EXISTS (SELECT 1 FROM public.institutionusers u
                        WHERE u.ins_id = a.ins_id AND u.ur_id = a.ur_id AND u.urname = 'Admin')) r
ON CONFLICT (ins_id, ur_id, menulabel) DO NOTHING;

-- PostgREST exposes only the kept schemas again.
SELECT public.expose_schema(NULL);
