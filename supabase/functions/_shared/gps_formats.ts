// GPS position formats the gps-ingest function accepts (2026-11-20; any
// tracker platform's "data forwarding" layout since 2026-12-04).
// Pure code (no Deno APIs) so it can be tested with plain Node.
//
// Read exactly, as their makers document them:
//  1. URL / form parameters -- the OsmAnd protocol of Traccar Client and of
//     many tracker platforms' "HTTP push":
//       id | deviceid | imei | uniqueId, lat | latitude, lon | lng | longitude,
//       timestamp (Unix seconds or ms, or ISO), speed (KNOTS, as OsmAnd) or
//       speed_kmph, bearing | heading | course, altitude, accuracy,
//       batt | battery (0-100), ignition, sat | satellites.
//  2. Traccar "position forwarding" JSON (forward.type = json):
//       {"position": {"latitude", "longitude", "fixTime", "speed" (knots),
//        "course", "altitude", "accuracy", "attributes": {"ignition",
//        "batteryLevel", "sat"}}, "device": {"uniqueId"}}
//  3. Traccar Client JSON: {"device_id", "location": {"timestamp",
//       "coords": {"latitude", "longitude", "speed" (m/s), "heading",
//       "altitude", "accuracy"}, "battery": {"level" (0-1)}}}
// Any other layout, so any tracker brand whose platform can send its data to
// a web address (flespi, Jimi/Tracksolid "data push", GeoJSON, a platform's
// own JSON or form fields):
//  4. Every object in the request -- also inside lists, nested objects, or
//     JSON text in a field -- that has a latitude and a longitude is a
//     position. The tracker id comes from that object, else from the object
//     around it, else from ?imei= (or ?id=) in the address. Field names match
//     loosely: case and "_", "-", "." are ignored, and a nested field matches
//     by its own name or its whole path ("position.latitude" = "latitude" =
//     "positionLatitude"); the names are in the lists below. Coordinates may
//     be degrees, degrees with N/S/E/W, millionths of a degree, NMEA
//     ddmm.mmmm, "lat,lon" in one field, or GeoJSON [lon, lat]. A speed
//     without a unit in its name is km/h.
//
// Options in the address:
//   speed_unit=kmh|knots|mps|mph  the unit of a speed without a unit in its
//                                 name (layout 1 otherwise reads knots)
//   tz=+05:30                     the zone of times sent without one. Without
//                                 it such a time is UTC, or India time when
//                                 UTC would put it in the future.
// The access key may come from ?key= (or token / api_key), the x-gps-key or
// x-api-key header, "Authorization: Bearer <key>" or basic auth, the end of
// the address (/gps-ingest/<key>), or a "key" field in the body. It is never
// stored.

export interface GpsPosition {
  imei: string;
  lat: number;
  lon: number;
  at?: string; // ISO time; the server uses "now" when missing
  speed_kmph?: number;
  heading?: number;
  altitude_m?: number;
  accuracy_m?: number;
  battery_pct?: number;
  ignition?: boolean;
  satellites?: number;
  raw?: unknown;
}

export interface ParsedRequest {
  /** Every key the request carries (address, headers, body); one must match. */
  keys: string[];
  positions: GpsPosition[];
  /** The field names the request carried, to explain one with no position. */
  fields: string[];
}

export type SpeedUnit = "kmh" | "knots" | "mps" | "mph";

export interface ParseOptions {
  /** Unit of a speed without a unit in its name (km/h; knots in layout 1). */
  speedUnit?: SpeedUnit;
  /** Minutes east of UTC of times sent without a time zone. */
  tzMinutes?: number;
  /** "Now" in milliseconds, for tests. */
  now?: number;
}

const KNOT_KMH = 1.852;
const MPS_KMH = 3.6;
const TO_KMH: Record<SpeedUnit, number> = { kmh: 1, knots: KNOT_KMH, mps: MPS_KMH, mph: 1.609344 };
const IST_MINUTES = 330;
const AHEAD_MS = 10 * 60 * 1000; // the database refuses a time further ahead
const MAX_POSITIONS = 1000;

type Bag = Record<string, unknown>;
/** One object's fields by name, nested ones by own name and by whole path. */
type Flat = Map<string, unknown>;
/** Tracker ids from the objects around (and the address of) a position. */
export interface Ctx {
  strong?: string;
  weak?: string;
}

// Field names, compared after norm(): lower case, letters and digits only.
// Earlier names win.
const KEY_NAMES = ["key", "gpskey", "token", "apikey", "accesskey", "authkey"];
const OPTION_NAMES = ["speedunit", "tz"];
const STRONG_ID = [
  "imei", "deviceimei", "trackerimei", "terminalimei", "imeino", "imeinumber",
  "uniqueid", "ident", "identifier", "deviceidentifier", "terminalid", "terminalno",
  "trackerid", "trackerno", "deviceid", "devid", "deviceno", "devicenumber",
  "devicecode", "deviceserial", "serialno", "serialnumber", "sn", "unitid",
];
const WEAK_ID = ["id", "device", "unit", "tracker", "terminal"];
const LAT = ["lat", "latitude", "gpslat", "lati", "latdeg", "latitudedeg"];
const LON = ["lon", "lng", "long", "longitude", "gpslng", "gpslon", "gpslong", "longi", "londeg", "lngdeg", "longitudedeg"];
const LAT_DIR = ["latdir", "latdirection", "latitudedir", "latitudedirection", "lathemisphere", "ns", "nsindicator"];
const LON_DIR = ["londir", "lngdir", "longdir", "londirection", "lngdirection", "longitudedir", "longitudedirection", "lonhemisphere", "ew", "ewindicator"];
/** One field holding both, latitude first ... */
const LAT_LON = ["latlng", "latlon", "latlong", "location", "position", "pos", "coords", "coord", "gps", "point", "loc", "geo"];
/** ... or longitude first (GeoJSON). */
const LON_LAT = ["coordinates", "lnglat", "lonlat", "longlat"];
const TIME = [
  "fixtime", "gpstime", "gpsdatetime", "devicetime", "datetime", "timestamp", "time", "ts", "at", "date",
  "utctime", "utcdatetime", "recordtime", "positiontime", "locationtime", "eventtime", "reporttime", "dt",
  "gatetime", "receivetime", "servertime", "createdat",
];
const SPEED: Array<[string, SpeedUnit | null]> = [
  ["speedkmph", "kmh"], ["speedkmh", "kmh"], ["speedkph", "kmh"], ["kmph", "kmh"], ["kmh", "kmh"], ["kph", "kmh"],
  ["speedknots", "knots"], ["speedknot", "knots"], ["speedkn", "knots"], ["knots", "knots"],
  ["speedmps", "mps"], ["speedms", "mps"], ["mps", "mps"],
  ["speedmph", "mph"], ["mph", "mph"],
  ["speed", null], ["gpsspeed", null], ["velocity", null], ["spd", null], ["groundspeed", null],
];
const HEADING = ["heading", "course", "bearing", "direction", "dir", "angle", "azimuth", "cog"];
const ALTITUDE = ["altitude", "altitudem", "alt", "elevation", "height"];
const ACCURACY = ["accuracy", "accuracym", "hacc", "horizontalaccuracy"];
const BATTERY = ["batterypct", "batterypercent", "batterypercentage", "batterylevel", "battery", "batt", "battlevel", "batlevel", "bat"];
const IGNITION = [
  "ignition", "ignitionstatus", "ignitionon", "ign", "engineignitionstatus", "engineignition",
  "acc", "accstatus", "accon", "engine", "engineon", "enginestatus",
];
const SATELLITES = [
  "satellites", "satellitecount", "sat", "sats", "satcount", "satnum", "numsat", "numsats",
  "gpsnum", "gpssat", "gpssatellites", "satsinuse", "satsused",
];

function num(v: unknown): number | undefined {
  if (v === null || v === undefined || v === "") return undefined;
  const n = typeof v === "number" ? v : Number(String(v).trim());
  return Number.isFinite(n) ? n : undefined;
}

/** A number at the start of the text too: "85%", "40 km/h". */
function numLoose(v: unknown): number | undefined {
  if (typeof v === "number") return Number.isFinite(v) ? v : undefined;
  if (typeof v !== "string") return undefined;
  const m = v.match(/^\s*([+-]?\d+(?:\.\d+)?)/);
  return m ? Number(m[1]) : undefined;
}

function bool(v: unknown): boolean | undefined {
  if (v === null || v === undefined || v === "") return undefined;
  if (typeof v === "boolean") return v;
  const s = String(v).trim().toLowerCase();
  if (["1", "true", "on", "yes"].includes(s)) return true;
  if (["0", "false", "off", "no"].includes(s)) return false;
  return undefined;
}

function str(v: unknown): string {
  return v === null || v === undefined ? "" : String(v).trim();
}

function norm(k: string): string {
  return k.toLowerCase().replace(/[^a-z0-9]/g, "");
}

function isPlain(v: unknown): v is Bag {
  return !!v && typeof v === "object" && !Array.isArray(v);
}

function isScalar(v: unknown): boolean {
  return typeof v === "string" || typeof v === "number" || typeof v === "boolean";
}

/**
 * Unix seconds, milliseconds or microseconds, an ISO date, "2026-12-04
 * 10:20:30", "04-12-2026 10:20:30" (day first) or 20261204102030 -> ISO;
 * undefined when unreadable or a date without a time.
 */
export function toIso(v: unknown, opts: ParseOptions = {}): string | undefined {
  if (v === null || v === undefined || v === "" || typeof v === "boolean" || typeof v === "object") return undefined;
  const s = String(v).trim();
  let ms: number | undefined;
  if (/^\d{14}$/.test(s)) {
    ms = wallClock([+s.slice(0, 4), +s.slice(4, 6), +s.slice(6, 8), +s.slice(8, 10), +s.slice(10, 12), +s.slice(12, 14), 0], undefined, opts);
  } else if (/^\d+(\.\d+)?$/.test(s)) {
    const n = Number(s);
    if (n < 1e9) return undefined; // not a Unix time (before 2001)
    ms = n > 1e15 ? n / 1000 : n > 1e12 ? n : n * 1000;
  } else {
    const time = "(?:[ T]+(\\d{1,2}):(\\d{2})(?::(\\d{2})(?:[.,](\\d+))?)?)?\\s*(Z|UTC|GMT|[+-]\\d{2}:?\\d{2})?$";
    const ymd = s.match(new RegExp("^(\\d{4})[-/.](\\d{1,2})[-/.](\\d{1,2})" + time, "i"));
    const dmy = ymd ? null : s.match(new RegExp("^(\\d{1,2})[-/.](\\d{1,2})[-/.](\\d{4})" + time, "i"));
    const m = ymd ?? dmy;
    if (m) {
      if (m[4] === undefined) return undefined; // a date alone is not the time of a position
      const [y, mo, d] = ymd ? [+m[1], +m[2], +m[3]] : [+m[3], +m[2], +m[1]];
      const frac = m[7] ? Math.round(Number("0." + m[7]) * 1000) : 0;
      ms = wallClock([y, mo, d, +m[4], +m[5], +(m[6] ?? 0), frac], m[8], opts);
    } else if (/(Z|UTC|GMT|[+-]\d{2}:?\d{2})$/i.test(s)) {
      // other texts only with their zone, so the server's own zone never counts
      const t = Date.parse(s);
      ms = isNaN(t) ? undefined : t;
    }
  }
  if (ms === undefined || !Number.isFinite(ms)) return undefined;
  const d = new Date(ms);
  return isNaN(d.getTime()) ? undefined : d.toISOString();
}

/** A clock reading [y, mo, d, h, mi, s, ms] in a zone, or in none -> Unix ms. */
function wallClock(c: number[], zone: string | undefined, opts: ParseOptions): number | undefined {
  const [y, mo, d, h, mi, s, frac] = c;
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59 || s > 60) return undefined;
  const wall = Date.UTC(y, mo - 1, d, h, mi, s, frac);
  if (zone) {
    if (/^(Z|UTC|GMT)$/i.test(zone)) return wall;
    const z = zone.match(/^([+-])(\d{2}):?(\d{2})$/)!;
    return wall - (z[1] === "-" ? -1 : 1) * (Number(z[2]) * 60 + Number(z[3])) * 60000;
  }
  if (opts.tzMinutes !== undefined) return wall - opts.tzMinutes * 60000;
  // No zone: UTC, unless that is in the future -- then the platform sent
  // India time (most Indian platforms do).
  const now = opts.now ?? Date.now();
  return wall > now + AHEAD_MS ? wall - IST_MINUTES * 60000 : wall;
}

/** A coordinate as sent: its number, and the hemisphere when a letter says. */
interface Part {
  n: number;
  neg?: boolean;
}

function coordPart(v: unknown): Part | undefined {
  if (typeof v === "number") return Number.isFinite(v) ? { n: v } : undefined;
  if (typeof v !== "string") return undefined;
  let s = v.trim().toUpperCase().replace(/°/g, "");
  let neg: boolean | undefined;
  const h = s.match(/[NSEW]/);
  if (h) {
    neg = h[0] === "S" || h[0] === "W";
    s = s.replace(/[NSEW]/g, "").trim();
  }
  if (/^[+-]?\d+,\d+$/.test(s)) s = s.replace(",", "."); // decimal comma
  if (!/^[+-]?\d+(\.\d+)?$/.test(s)) return undefined;
  return { n: Number(s), neg };
}

/** NMEA ddmm.mmmm (dddmm.mmmm) -> degrees. */
function nmea(v: number): number | undefined {
  const a = Math.abs(v), deg = Math.floor(a / 100), min = a - deg * 100;
  return min >= 60 ? undefined : Math.sign(v) * (deg + min / 60);
}

/** Degrees, NMEA or millionths of a degree -> degrees. */
function toDegrees(lat: number, lon: number): [number, number] | undefined {
  const ok = (a: number, b: number) => Math.abs(a) <= 90 && Math.abs(b) <= 180;
  if (ok(lat, lon)) return [lat, lon];
  if (Math.abs(lat) >= 100 && Math.abs(lat) < 9060 && Math.abs(lon) >= 100 && Math.abs(lon) < 18060) {
    const a = nmea(lat), b = nmea(lon);
    if (a !== undefined && b !== undefined && ok(a, b)) return [a, b];
  }
  for (const f of [1e6, 1e7, 1e5]) {
    if (ok(lat / f, lon / f)) return [lat / f, lon / f];
  }
  return undefined;
}

function pick(b: Bag, ...names: string[]): unknown {
  for (const n of names) {
    if (b[n] !== undefined && b[n] !== null && b[n] !== "") return b[n];
  }
  return undefined;
}

/**
 * Only the fields that are set, and only values the database can keep: a
 * heading in 0-359, a battery in 0-100, up to 99 satellites, no negative
 * speed (an odd one is dropped, not the position).
 */
function clean(p: GpsPosition): GpsPosition {
  if (p.heading !== undefined) p.heading = ((p.heading % 360) + 360) % 360;
  if (p.battery_pct !== undefined && (p.battery_pct < 0 || p.battery_pct > 100)) p.battery_pct = undefined;
  if (p.satellites !== undefined && (p.satellites < 0 || p.satellites > 99)) p.satellites = undefined;
  if (p.speed_kmph !== undefined && p.speed_kmph < 0) p.speed_kmph = undefined;
  const out: GpsPosition = { imei: p.imei, lat: p.lat, lon: p.lon };
  for (const k of ["at", "speed_kmph", "heading", "altitude_m", "accuracy_m", "battery_pct", "ignition", "satellites", "raw"] as const) {
    if (p[k] !== undefined) (out as unknown as Bag)[k] = p[k];
  }
  return out;
}

/** Format 1: flat parameters (query string or form body). */
export function fromParams(b: Bag, opts: ParseOptions = {}): GpsPosition | null {
  const imei = str(pick(b, "id", "deviceid", "device_id", "imei", "uniqueId", "uniqueid"));
  const lat = num(pick(b, "lat", "latitude"));
  const lon = num(pick(b, "lon", "lng", "long", "longitude"));
  if (!imei || lat === undefined || lon === undefined) return null;
  if (Math.abs(lat) > 90 || Math.abs(lon) > 180) return null; // another layout: read by format 4
  const kmh = num(pick(b, "speed_kmph", "kmph", "speed_kmh"));
  const sp = num(b["speed"]);
  return clean({
    imei,
    lat,
    lon,
    at: toIso(pick(b, "timestamp", "time", "fixtime", "at"), opts),
    speed_kmph: kmh ?? (sp === undefined ? undefined : sp * TO_KMH[opts.speedUnit ?? "knots"]),
    heading: num(pick(b, "bearing", "heading", "course")),
    altitude_m: num(pick(b, "altitude", "alt")),
    accuracy_m: num(pick(b, "accuracy", "acc")),
    battery_pct: num(pick(b, "batt", "battery", "batteryLevel")),
    ignition: bool(pick(b, "ignition", "acc_on")),
    satellites: num(pick(b, "sat", "satellites")),
    raw: b,
  });
}

/**
 * An object's fields: its own by name, then dotted names also by their last
 * part, then nested ones by whole path and by own name (nearer first).
 */
function flatten(o: Bag): Flat {
  const out: Flat = new Map();
  const isPair = (v: unknown) => Array.isArray(v) && (v.length === 2 || v.length === 3) && v.every((x) => coordPart(x) !== undefined);
  const nested: Array<[string, Bag, number]> = [];
  const dotted: Array<[string, unknown]> = [];
  for (const [k, v] of Object.entries(o)) {
    if (isScalar(v) || isPair(v)) {
      out.set(norm(k), v);
      // a path written as one name ("position.latitude", as flespi sends)
      // also answers to its last part; only dots, so "max_speed" is no speed
      if (k.includes(".")) dotted.push([norm(k.slice(k.lastIndexOf(".") + 1)), v]);
    } else if (isPlain(v)) nested.push([norm(k), v, 1]);
  }
  for (const [n, v] of dotted) if (n && !out.has(n)) out.set(n, v);
  while (nested.length) {
    const [path, b, depth] = nested.shift()!;
    for (const [k, v] of Object.entries(b)) {
      const n = norm(k);
      if (isScalar(v) || isPair(v)) {
        if (!out.has(path + n)) out.set(path + n, v);
        if (!out.has(n)) out.set(n, v);
      } else if (isPlain(v) && depth < 4) nested.push([path + n, v, depth + 1]);
    }
  }
  return out;
}

/** The first of the names whose value reads. */
function firstOf<T>(flat: Flat, names: readonly string[], read: (v: unknown) => T | undefined): T | undefined {
  for (const n of names) {
    const v = flat.get(n);
    if (v === undefined || v === null || v === "") continue;
    const r = read(v);
    if (r !== undefined) return r;
  }
  return undefined;
}

function idOf(v: unknown): string | undefined {
  if (typeof v === "number") return Number.isInteger(v) && v >= 0 ? String(v) : undefined;
  if (typeof v !== "string") return undefined;
  const s = v.trim();
  return s && s.length <= 64 ? s : undefined;
}

function dirNeg(v: unknown, neg: "S" | "W"): boolean | undefined {
  const s = str(v).toUpperCase();
  if (s[0] === neg) return true;
  if (s[0] === (neg === "S" ? "N" : "E")) return false;
  return undefined;
}

function pairOf(v: unknown, lonFirst: boolean): [Part, Part] | undefined {
  let parts: unknown[] | undefined;
  if (Array.isArray(v)) parts = v;
  else if (typeof v === "string") parts = v.trim().split(/\s*[,;]\s*|\s+/);
  if (!parts || parts.length < 2 || parts.length > 3) return undefined;
  const a = coordPart(parts[0]), b = coordPart(parts[1]);
  if (!a || !b) return undefined;
  return lonFirst ? [b, a] : [a, b];
}

function latLon(flat: Flat): [number, number] | undefined {
  let a = firstOf(flat, LAT, coordPart), b = firstOf(flat, LON, coordPart);
  if (!a || !b) {
    const pair = firstOf(flat, LAT_LON, (v) => pairOf(v, false)) ?? firstOf(flat, LON_LAT, (v) => pairOf(v, true));
    if (!pair) return undefined;
    [a, b] = pair;
  }
  const d = toDegrees(a.n, b.n);
  if (!d) return undefined;
  let [lat, lon] = d;
  const latNeg = a.neg ?? firstOf(flat, LAT_DIR, (v) => dirNeg(v, "S"));
  const lonNeg = b.neg ?? firstOf(flat, LON_DIR, (v) => dirNeg(v, "W"));
  if (latNeg !== undefined) lat = latNeg ? -Math.abs(lat) : Math.abs(lat);
  if (lonNeg !== undefined) lon = lonNeg ? -Math.abs(lon) : Math.abs(lon);
  return [lat, lon];
}

/** Format 4: one object with a position, read by its field names. */
function recordFrom(o: Bag, flat: Flat, ctx: Ctx, opts: ParseOptions): GpsPosition | null {
  const ll = latLon(flat);
  if (!ll) return null;
  const imei = firstOf(flat, STRONG_ID, idOf) ?? ctx.strong ?? firstOf(flat, WEAK_ID, idOf) ?? ctx.weak;
  if (!imei) return null;
  let at = firstOf(flat, TIME, (v) => toIso(v, opts));
  if (!at && flat.has("date") && flat.has("time")) at = toIso(`${str(flat.get("date"))} ${str(flat.get("time"))}`, opts);
  let speed: number | undefined;
  for (const [n, unit] of SPEED) {
    const v = numLoose(flat.get(n));
    if (v !== undefined) {
      speed = v * TO_KMH[unit ?? opts.speedUnit ?? "kmh"];
      break;
    }
  }
  let battery = firstOf(flat, BATTERY, numLoose);
  if (battery !== undefined && battery > 0 && battery < 1) battery = Math.round(battery * 100); // a 0-1 level
  return clean({
    imei,
    lat: ll[0],
    lon: ll[1],
    at,
    speed_kmph: speed,
    heading: firstOf(flat, HEADING, numLoose),
    altitude_m: firstOf(flat, ALTITUDE, numLoose),
    accuracy_m: firstOf(flat, ACCURACY, numLoose),
    battery_pct: battery,
    ignition: firstOf(flat, IGNITION, bool),
    satellites: firstOf(flat, SATELLITES, numLoose),
    raw: o,
  });
}

/** Format 4: every position anywhere in a value. */
function walk(v: unknown, ctx: Ctx, out: GpsPosition[], opts: ParseOptions, depth: number): void {
  if (depth > 8 || out.length >= MAX_POSITIONS) return;
  if (typeof v === "string") {
    const t = v.trim();
    if (t.length > 2 && (t.startsWith("{") || t.startsWith("["))) {
      try {
        walk(JSON.parse(t), ctx, out, opts, depth + 1); // JSON text in a field
      } catch {
        // not JSON
      }
    }
    return;
  }
  if (Array.isArray(v)) {
    for (const x of v) walk(x, ctx, out, opts, depth + 1);
    return;
  }
  if (!isPlain(v)) return;
  const flat = flatten(v);
  const rec = recordFrom(v, flat, ctx, opts);
  if (rec) {
    out.push(rec);
    return;
  }
  const inner: Ctx = { strong: firstOf(flat, STRONG_ID, idOf) ?? ctx.strong, weak: firstOf(flat, WEAK_ID, idOf) ?? ctx.weak };
  for (const x of Object.values(v)) {
    if (typeof x === "object" || typeof x === "string") walk(x, inner, out, opts, depth + 1);
  }
}

/** Formats 2-4: one JSON value (object or list). */
export function fromJson(j: unknown, opts: ParseOptions = {}, ctx: Ctx = {}): GpsPosition[] {
  if (Array.isArray(j)) return j.slice(0, MAX_POSITIONS).flatMap((x) => fromJson(x, opts, ctx));
  if (isPlain(j)) {
    const o = j;
    // 2. Traccar position forwarding
    if (isPlain(o.position)) {
      const p = o.position;
      const dev = (isPlain(o.device) ? o.device : {}) as Bag;
      const a = (isPlain(p.attributes) ? p.attributes : {}) as Bag;
      const imei = str(pick(dev, "uniqueId", "uniqueid") ?? pick(p, "deviceId"));
      const lat = num(p.latitude), lon = num(p.longitude);
      if (imei && lat !== undefined && lon !== undefined) {
        const kn = num(p.speed);
        return [clean({
          imei, lat, lon,
          at: toIso(pick(p, "fixTime", "deviceTime", "serverTime"), opts),
          speed_kmph: kn === undefined ? undefined : kn * KNOT_KMH,
          heading: num(p.course),
          altitude_m: num(p.altitude),
          accuracy_m: num(p.accuracy),
          battery_pct: num(pick(a, "batteryLevel", "battery")),
          ignition: bool(a.ignition),
          satellites: num(pick(a, "sat", "satellites")),
          raw: o,
        })];
      }
    }
    // 3. Traccar Client JSON
    if (isPlain(o.location)) {
      const l = o.location;
      const c = (isPlain(l.coords) ? l.coords : {}) as Bag;
      const bat = (isPlain(l.battery) ? l.battery : {}) as Bag;
      const imei = str(pick(o, "device_id", "id", "imei"));
      const lat = num(c.latitude), lon = num(c.longitude);
      if (imei && lat !== undefined && lon !== undefined) {
        const mps = num(c.speed);
        const level = num(bat.level);
        return [clean({
          imei, lat, lon,
          at: toIso(l.timestamp, opts),
          speed_kmph: mps === undefined || mps < 0 ? undefined : mps * MPS_KMH,
          heading: num(c.heading),
          altitude_m: num(c.altitude),
          accuracy_m: num(c.accuracy),
          battery_pct: level === undefined ? undefined : Math.round(level <= 1 ? level * 100 : level),
          raw: o,
        })];
      }
    }
  }
  // 4. any other layout
  const out: GpsPosition[] = [];
  walk(j, ctx, out, opts, 0);
  return out;
}

/** speed_unit= and tz= from the address. */
function optionsFrom(q: Bag, now?: number): ParseOptions {
  const o: ParseOptions = {};
  if (now !== undefined) o.now = now;
  let unit = "", tz = "";
  for (const [k, v] of Object.entries(q)) {
    if (norm(k) === "speedunit") unit = str(v).toLowerCase().replace(/[^a-z]/g, "");
    if (norm(k) === "tz") tz = str(v);
  }
  const units: Record<string, SpeedUnit> = { kmh: "kmh", kmph: "kmh", kph: "kmh", knots: "knots", knot: "knots", kn: "knots", mps: "mps", ms: "mps", mph: "mph" };
  if (units[unit]) o.speedUnit = units[unit];
  // "+" in an address reads as a space, so "+05:30" arrives as "05:30"
  const m = tz.match(/^(?:UTC|GMT)?\s*([+-])?\s*(\d{1,2})(?::?(\d{2}))?$/i);
  if (/^(IST|Asia\/(Kolkata|Calcutta))$/i.test(tz)) o.tzMinutes = IST_MINUTES;
  else if (/^(UTC|GMT|Z)$/i.test(tz)) o.tzMinutes = 0;
  else if (m) o.tzMinutes = (m[1] === "-" ? -1 : 1) * (Number(m[2]) * 60 + Number(m[3] ?? 0));
  return o;
}

/** Field names of a request body, nested ones as "a.b", for the "no position" answer. */
function fieldNames(v: unknown, prefix = "", depth = 0, out: string[] = []): string[] {
  if (Array.isArray(v)) return v.length ? fieldNames(v[0], prefix, depth, out) : out;
  if (typeof v === "string" && depth > 0) {
    const t = v.trim();
    if (t.startsWith("{") || t.startsWith("[")) {
      try {
        return fieldNames(JSON.parse(t), prefix, depth, out);
      } catch {
        return out;
      }
    }
  }
  if (!isPlain(v) || depth > 3) return out;
  for (const [k, x] of Object.entries(v)) {
    if (KEY_NAMES.includes(norm(k)) || out.length >= 40) continue;
    const name = (prefix ? `${prefix}.${k}` : k).slice(0, 60);
    out.push(name);
    if (x && (typeof x === "object" || typeof x === "string")) fieldNames(x, name, depth + 1, out);
  }
  return out;
}

/** Takes the key out of what is stored, wherever and under whatever name it came. */
function scrub(v: unknown, keys: string[], depth = 0): void {
  if (depth > 6 || !v || typeof v !== "object") return;
  if (Array.isArray(v)) {
    for (const x of v) scrub(x, keys, depth + 1);
    return;
  }
  const o = v as Bag;
  for (const k of Object.keys(o)) {
    const x = o[k];
    if (KEY_NAMES.includes(norm(k)) || (typeof x === "string" && keys.includes(x.trim()))) delete o[k];
    else scrub(x, keys, depth + 1);
  }
}

/** Everything one request carries: its keys and its positions. */
export function parseRequest(
  url: URL,
  headers: { get(name: string): string | null },
  body: string,
  now?: number,
): ParsedRequest {
  const keys: string[] = [];
  const addKey = (v: unknown) => {
    const s = typeof v === "string" ? v.trim() : "";
    if (s && s.length <= 256 && !keys.includes(s)) keys.push(s);
  };
  const q: Bag = Object.fromEntries(url.searchParams.entries());
  const opts = optionsFrom(q, now);
  const qFields: Bag = {};
  for (const [k, v] of Object.entries(q)) {
    if (KEY_NAMES.includes(norm(k))) addKey(v);
    else if (!OPTION_NAMES.includes(norm(k))) qFields[k] = v;
  }
  addKey(headers.get("x-gps-key"));
  addKey(headers.get("x-api-key"));
  const auth = (headers.get("authorization") || "").trim();
  const scheme = auth.match(/^(\w+)\s+(.+)$/);
  if (scheme && scheme[1].toLowerCase() === "basic") {
    try {
      const [user, ...pass] = atob(scheme[2].trim()).split(":");
      addKey(user);
      addKey(pass.join(":"));
    } catch {
      // not base64
    }
  } else if (scheme) addKey(scheme[2]);
  else addKey(auth);
  const segs = url.pathname.split("/").filter(Boolean);
  const at = segs.indexOf("gps-ingest");
  if (at >= 0 && segs[at + 1]) {
    try {
      addKey(decodeURIComponent(segs[at + 1]));
    } catch {
      // a broken %-escape: not a key
    }
  }

  const positions: GpsPosition[] = [];
  const fields: string[] = Object.keys(qFields);
  // an id in the address belongs to every position in the body
  const qFlat = flatten(qFields);
  const qCtx: Ctx = { strong: firstOf(qFlat, [...STRONG_ID, ...WEAK_ID], idOf) };
  const fromQuery = fromParams(qFields, opts);
  if (fromQuery) positions.push(fromQuery);
  else positions.push(...fromJson(qFields, opts));

  const text = body.trim();
  if (text) {
    const type = (headers.get("content-type") || "").toLowerCase();
    if (type.includes("json") || text.startsWith("{") || text.startsWith("[")) {
      try {
        const j = JSON.parse(text);
        if (isPlain(j)) {
          for (const [k, v] of Object.entries(j)) if (KEY_NAMES.includes(norm(k))) addKey(v);
        }
        positions.push(...fromJson(j, opts, qCtx));
        fields.push(...fieldNames(j));
      } catch {
        // not JSON after all: no positions from the body
        fields.push("(body is not JSON)");
      }
    } else {
      const form: Bag = {};
      for (const [k, v] of new URLSearchParams(text).entries()) {
        if (KEY_NAMES.includes(norm(k))) addKey(v);
        else form[k] = v;
      }
      const p = fromParams(form, opts);
      if (p) positions.push(p);
      else positions.push(...fromJson(form, opts, qCtx));
      fields.push(...fieldNames(form));
    }
  }
  for (const p of positions) scrub(p.raw, keys);
  return { keys, positions: positions.slice(0, MAX_POSITIONS), fields: [...new Set(fields)].slice(0, 40) };
}

/** Same length and same characters, without stopping at the first difference. */
export function sameKey(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
