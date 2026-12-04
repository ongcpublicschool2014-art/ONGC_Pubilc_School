# gps-ingest: bus positions from GPS trackers

The buses' GPS trackers send their positions to this function, and the parents' School Bus map shows where each bus is.

## How a position reaches the map

1. A tracker, its vendor's platform or a Traccar server sends the position here over HTTPS.
2. This function checks the key and reads the positions. The layouts it accepts are listed in `../_shared/gps_formats.ts`.
3. It stores the position through `public.tr_gps_ingest`, using the service role. That database function:
   - finds the tracker by its IMEI,
   - finds the vehicle it is fitted to on that day,
   - stores the ping,
   - updates the vehicle's latest position, and today's trip if one is in progress.
4. The parent app reads the latest position through `tr_parent_bus`, and the map refreshes every 20 seconds.

A position is shown as **live** for 10 minutes. After that, parents see "Last seen … ago".

## One-time setup (for each Supabase project)

You need a Supabase CLI login that can reach the **school** project.

```
supabase login
supabase secrets set GPS_INGEST_KEY=<a long random text, 32+ characters> --project-ref <ref>
supabase functions deploy gps-ingest --no-verify-jwt --project-ref <ref>
```

- **The key:** keep `GPS_INGEST_KEY` private. Only the tracker platform needs it.
- **Why `--no-verify-jwt`:** trackers can't send a Supabase token. The key replaces it.
- **The project refs:** live is `xjdvrrcmvyjocxynmhql`, test is `esgguehqlymultdyccae`.

## In the desktop app (once per tracker)

1. In **Transport → Vehicles → GPS Devices**, add the tracker with its **IMEI**, exactly as the tracker reports it.
2. In **GPS Mapping**, fit the tracker to its vehicle, from the date it went on.

A position from an IMEI that isn't listed, or that isn't fitted to a vehicle, is skipped. The reply says why.

## Pointing the trackers here

The address is:
`https://<ref>.supabase.co/functions/v1/gps-ingest?key=<GPS_INGEST_KEY>`

Every school has its own address and key. Any tracker brand works in one of these ways:

- **The tracker's own platform** (its app or website), if it has "HTTP push", "data forwarding" or a "webhook": give it the address above. No extra server is needed. Since 2026-12-04, the function reads nearly any layout:
  - JSON, form fields, or JSON text inside a form field;
  - one position or a list of them, nested as deep as the platform likes;
  - the tracker id anywhere around the position, or `&imei=` added to the address.

  Field names are matched loosely; see the lists in `../_shared/gps_formats.ts`. Coordinates can be:
  - degrees, or degrees with N/S/E/W;
  - millionths of a degree;
  - NMEA `ddmm.mmmm`;
  - `"lat,lon"` in one field, or GeoJSON.

  Two optional settings in the address:
  - `&speed_unit=kmh|knots|mps|mph` sets the unit of a plain `speed` field. The default is km/h, or knots for OsmAnd parameters.
  - `&tz=+05:30` sets the zone of times sent without one. Without it, such a time is read as UTC, unless that would put it in the future; then it's read as India time.
- **Traccar Client app on a phone:** set the server URL to the address above, and set the device identifier to the IMEI typed in GPS Devices.
- **Trackers that can only send to an IP address and port** (GT06/Concox, Teltonika and similar): Supabase can't receive those. The school runs the free Traccar gateway, which forwards here. See [gps-gateway/README.md](../../../gps-gateway/README.md) for the one-file setups, Windows PC or Linux server.

If a platform can't put `?key=` in the address, the key can also come from any of these:
- the `x-gps-key` or `x-api-key` header;
- `Authorization: Bearer <key>`, or basic auth with the key as the user or password (not yet tried on Supabase);
- the end of the address: `.../gps-ingest/<key>`;
- a `key` field in the body.

The key is never stored.

## Replies

| Status | Meaning |
|---|---|
| 200 | `{"received", "stored", "live", "skipped": [{"imei", "reason"}]}`: some positions may have been skipped, with the reason. |
| 400 | No position found in the request: it needs a tracker id or IMEI, plus a latitude and longitude. `fields_seen` lists the field names that came (never their values). Send that list to the developer to add a new platform's names. The same list is in the function's logs. |
| 401 | The key is wrong or missing. |
| 503 | `GPS_INGEST_KEY` isn't set on the project. |

A position is skipped when:
- the device is unknown or switched off,
- it isn't fitted to a vehicle,
- its position is 0/0 or out of range,
- the device clock is more than 10 minutes ahead,
- it's more than 7 days old.
