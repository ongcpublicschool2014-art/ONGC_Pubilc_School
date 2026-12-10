// Checks of gps_formats.ts (2026-12-04): the five layouts read before 2026-12-04
// give the same positions as the reader of that time (frozen below), and the
// other platforms' layouts, the key and the limits work.
// Run from the project folder (Node 22.18 or later):
//   node supabase/functions/_shared/gps_formats_check.mts
import assert from "node:assert/strict";
import * as NEW from "./gps_formats.ts";

// what the reader before 2026-12-04 gave for the cases in "old" below
const BEFORE = [[{"imei":"860000000000001","lat":12.97,"lon":77.59,"at":"2025-12-03T22:13:20.000Z","speed_kmph":18.52,"heading":90,"altitude_m":900,"accuracy_m":5,"battery_pct":80,"ignition":true,"satellites":9,"raw":{"id":"860000000000001","lat":"12.97","lon":"77.59","timestamp":"1764800000","speed":"10","bearing":"90","altitude":"900","accuracy":"5","batt":"80","ignition":"true","sat":"9"}}],[{"imei":"860000000000001","lat":12.97,"lon":77.59,"at":"2025-12-03T22:13:20.000Z","speed_kmph":0,"raw":{"id":"860000000000001","lat":"12.97","lon":"77.59","timestamp":"1764800000000","speed":"0"}}],[{"imei":"860000000000002","lat":12.9716,"lon":77.5946,"at":"2026-12-04T04:50:00.000Z","speed_kmph":37.04,"heading":45,"altitude_m":910,"accuracy_m":0,"battery_pct":66,"ignition":true,"satellites":7,"raw":{"position":{"id":9,"deviceId":3,"latitude":12.9716,"longitude":77.5946,"fixTime":"2026-12-04T04:50:00.000+00:00","speed":20,"course":45,"altitude":910,"accuracy":0,"attributes":{"ignition":true,"batteryLevel":66,"sat":7}},"device":{"id":3,"uniqueId":"860000000000002"}}}],[{"imei":"123456","lat":12.97,"lon":77.59,"at":"2026-12-04T04:55:00.000Z","speed_kmph":18,"heading":10,"altitude_m":1,"accuracy_m":3,"battery_pct":50,"raw":{"device_id":"123456","location":{"timestamp":"2026-12-04T04:55:00.000Z","coords":{"latitude":12.97,"longitude":77.59,"speed":5,"heading":10,"altitude":1,"accuracy":3},"battery":{"level":0.5}}}}],[{"imei":"860000000000003","lat":12.9,"lon":77.5,"at":"2026-12-04T04:00:00.000Z","speed_kmph":30,"heading":100,"battery_pct":90,"ignition":false,"satellites":6,"raw":{"imei":"860000000000003","lat":12.9,"lon":77.5,"at":"2026-12-04T04:00:00Z","speed_kmph":30,"heading":100,"battery":90,"ignition":false,"satellites":6}},{"imei":"860000000000004","lat":13,"lon":80.2,"raw":{"imei":"860000000000004","lat":"13.0","lon":"80.2"}}]];

const K = "k3y-0123456789abcdef-0123456789";
const NOW = Date.UTC(2026, 11, 4, 5, 0, 0); // 10:30 in India
const hdr = (h: Record<string, string> = {}) => ({ get: (n: string) => h[n.toLowerCase()] ?? null });
const run = (url: string, body = "", h: Record<string, string> = {}) =>
  NEW.parseRequest(new URL(url), hdr(h), body, NOW);
const BASE = "https://x.supabase.co/functions/v1/gps-ingest";

let pass = 0, fail = 0;
function t(name: string, f: () => void) {
  try { f(); pass++; console.log("PASS", name); } catch (e) { fail++; console.log("FAIL", name, "\n   ", (e as Error).message.split("\n").slice(0, 12).join("\n    ")); }
}
const near = (a: number | undefined, b: number, d = 1e-6) => assert.ok(a !== undefined && Math.abs(a - b) < d, `${a} != ${b}`);
const noKey = (v: unknown) => assert.ok(!JSON.stringify(v).includes(K), "the key is in what would be stored");

// ---- 1. the old layouts give the same positions as before ----
const old = [
  { name: "OsmAnd parameters in the address", url: `${BASE}?key=${K}&id=860000000000001&lat=12.97&lon=77.59&timestamp=1764800000&speed=10&bearing=90&altitude=900&accuracy=5&batt=80&ignition=true&sat=9`, body: "", h: {} },
  { name: "OsmAnd form body", url: BASE, body: `key=${K}&id=860000000000001&lat=12.97&lon=77.59&timestamp=1764800000000&speed=0`, h: { "content-type": "application/x-www-form-urlencoded" } },
  { name: "Traccar forwarding JSON", url: `${BASE}?key=${K}`, body: JSON.stringify({ position: { id: 9, deviceId: 3, latitude: 12.9716, longitude: 77.5946, fixTime: "2026-12-04T04:50:00.000+00:00", speed: 20, course: 45, altitude: 910, accuracy: 0, attributes: { ignition: true, batteryLevel: 66, sat: 7 } }, device: { id: 3, uniqueId: "860000000000002" } }), h: { "content-type": "application/json" } },
  { name: "Traccar Client JSON", url: BASE, body: JSON.stringify({ device_id: "123456", location: { timestamp: "2026-12-04T04:55:00.000Z", coords: { latitude: 12.97, longitude: 77.59, speed: 5, heading: 10, altitude: 1, accuracy: 3 }, battery: { level: 0.5 } } }), h: { "x-gps-key": K } },
  { name: "simple JSON list", url: `${BASE}?key=${K}`, body: JSON.stringify([{ imei: "860000000000003", lat: 12.9, lon: 77.5, at: "2026-12-04T04:00:00Z", speed_kmph: 30, heading: 100, battery: 90, ignition: false, satellites: 6 }, { imei: "860000000000004", lat: "13.0", lon: "80.2" }]), h: {} },
];
for (const c of old) {
  t(`same as before: ${c.name}`, () => {
    const b = run(c.url, c.body, c.h);
    assert.ok(BEFORE[old.indexOf(c)].length > 0);
    assert.deepEqual(b.positions, BEFORE[old.indexOf(c)]);
    assert.ok(b.keys.includes(K));
    noKey(b.positions);
  });
}

// ---- 2. other platforms' layouts ----
t("flespi stream (dotted names, km/h)", () => {
  const r = run(`${BASE}?key=${K}`, JSON.stringify([{ ident: "860000000000010", "device.id": 555, "position.latitude": 12.97, "position.longitude": 77.59, "position.speed": 36, "position.direction": 180, "position.satellites": 11, timestamp: 1796360400.5, "battery.level": 76, "engine.ignition.status": true }]));
  assert.equal(r.positions.length, 1);
  const p = r.positions[0];
  assert.equal(p.imei, "860000000000010");
  near(p.lat, 12.97); near(p.lon, 77.59); near(p.speed_kmph, 36);
  assert.equal(p.heading, 180); assert.equal(p.satellites, 11); assert.equal(p.battery_pct, 76); assert.equal(p.ignition, true);
  assert.equal(p.at, "2026-12-04T05:00:00.500Z");
});

t("Jimi-style form push: JSON text in a field, India time without a zone", () => {
  const list = [{ imei: "860000000000011", lat: "12.9716", lng: "77.5946", gpsTime: "2026-12-04 10:20:30", gpsSpeed: "40", direction: "270", acc: "1", gpsNum: "8" }];
  const r = run(`${BASE}?key=${K}`, `token=platform-own-token&data_list=${encodeURIComponent(JSON.stringify(list))}`, { "content-type": "application/x-www-form-urlencoded" });
  assert.equal(r.positions.length, 1);
  const p = r.positions[0];
  assert.equal(p.imei, "860000000000011");
  near(p.lat, 12.9716); near(p.lon, 77.5946); near(p.speed_kmph, 40);
  assert.equal(p.heading, 270); assert.equal(p.ignition, true); assert.equal(p.satellites, 8);
  assert.equal(p.at, "2026-12-04T04:50:30.000Z"); // 10:20:30 India time
  assert.ok(!JSON.stringify(p.raw).includes("platform-own-token"));
});

t("a time without a zone that is already past reads as UTC", () => {
  const r = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5, time: "2026-12-04 04:40:00" }));
  assert.equal(r.positions[0].at, "2026-12-04T04:40:00.000Z");
});

t("tz= in the address (+ arrives as a space)", () => {
  const r = run(`${BASE}?key=${K}&tz=+05:30`, JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5, time: "2026-12-04 08:00:00" }));
  assert.equal(r.positions[0].at, "2026-12-04T02:30:00.000Z");
  const r2 = run(`${BASE}?key=${K}&tz=UTC`, JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5, time: "2026-12-04 10:20:00" }));
  assert.equal(r2.positions[0].at, "2026-12-04T10:20:00.000Z"); // told UTC: kept, even in the future
});

t("GeoJSON feature collection ([lon, lat])", () => {
  const r = run(`${BASE}?key=${K}`, JSON.stringify({ type: "FeatureCollection", features: [{ type: "Feature", geometry: { type: "Point", coordinates: [77.59, 12.97] }, properties: { imei: "860000000000012", time: "2026-12-04T04:59:00Z", speed: 12 } }] }));
  assert.equal(r.positions.length, 1);
  const p = r.positions[0];
  near(p.lat, 12.97); near(p.lon, 77.59); assert.equal(p.imei, "860000000000012"); near(p.speed_kmph, 12);
});

t("wrapper with the id outside a list of points; N/E letters; day-first date", () => {
  const r = run(`${BASE}?key=${K}`, JSON.stringify({ code: 0, msg: "ok", data: { device: { imei: "860000000000013", name: "Bus 4" }, points: [{ latitude: "12.97N", longitude: "77.59E", time: "04-12-2026 10:20:30" }, { latitude: "12.98N", longitude: "77.60E", time: "04-12-2026 10:21:00" }] } }));
  assert.equal(r.positions.length, 2);
  assert.equal(r.positions[0].imei, "860000000000013");
  assert.equal(r.positions[1].imei, "860000000000013");
  near(r.positions[1].lat, 12.98);
  assert.equal(r.positions[0].at, "2026-12-04T04:50:30.000Z");
});

t("millionths of a degree", () => {
  const p = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "5", lat: 12971600, lng: 77594600 })).positions[0];
  near(p.lat, 12.9716); near(p.lon, 77.5946);
  const q = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "5", lat: 129716000, lng: 775946000 })).positions[0];
  near(q.lat, 12.9716); near(q.lon, 77.5946);
});

t("NMEA ddmm.mmmm with N/S and E/W fields", () => {
  const p = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "6", lat: "1258.2960", ns: "N", lon: "07735.6760", ew: "E" })).positions[0];
  near(p.lat, 12 + 58.296 / 60); near(p.lon, 77 + 35.676 / 60);
  const s = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "6", lat: "3352.1234", ns: "S", lon: "15112.5678", ew: "E" })).positions[0];
  assert.ok(s.lat < 0 && s.lon > 0);
});

t("NMEA in the address (OsmAnd names) is read too", () => {
  const p = run(`${BASE}?key=${K}&id=7&lat=1258.2960&lon=07735.6760`).positions[0];
  near(p.lat, 12 + 58.296 / 60);
});

t("lat,lon in one field; device id under another name", () => {
  const p = run(`${BASE}?key=${K}`, JSON.stringify({ deviceId: "AB12", latlng: "12.97, 77.59", speed_mph: 10 })).positions[0];
  assert.equal(p.imei, "AB12"); near(p.lat, 12.97); near(p.lon, 77.59); near(p.speed_kmph, 16.09344);
});

t("IMEI in the address, points in the body", () => {
  const r = run(`${BASE}?key=${K}&imei=860000000000014`, JSON.stringify([{ id: 99001, lat: 12.9, lon: 77.5 }, { id: 99002, lat: 12.91, lon: 77.51 }]));
  assert.equal(r.positions.length, 2);
  assert.equal(r.positions[0].imei, "860000000000014"); // the address beats a message number
});

t("speed_unit=knots for a plain speed", () => {
  const p = run(`${BASE}?key=${K}&speed_unit=knots`, JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5, speed: 10 })).positions[0];
  near(p.speed_kmph, 18.52);
});

t("values the database cannot keep are dropped, not the position", () => {
  const p = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5, heading: 450, battery: 4100, satellites: 200, speed: -1 })).positions[0];
  assert.equal(p.heading, 90); assert.equal(p.battery_pct, undefined); assert.equal(p.satellites, undefined); assert.equal(p.speed_kmph, undefined);
  const q = run(`${BASE}?key=${K}&id=1&lat=12.9&lon=77.5&bearing=-90&batt=250`).positions[0];
  assert.equal(q.heading, 270); assert.equal(q.battery_pct, undefined);
});

t("a date without a time is not taken as the time", () => {
  const p = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5, date: "2026-12-04" })).positions[0];
  assert.equal(p.at, undefined);
  const q = run(`${BASE}?key=${K}`, JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5, date: "2026-12-04", time: "04:30:00" })).positions[0];
  assert.equal(q.at, "2026-12-04T04:30:00.000Z");
});

t("no tracker id anywhere: no position", () => {
  assert.equal(run(`${BASE}?key=${K}`, JSON.stringify({ lat: 12.9, lon: 77.5 })).positions.length, 0);
});

t("no position: the answer names the fields that came (never values or the key)", () => {
  const r = run(`${BASE}?key=${K}&vehicle=TN01`, JSON.stringify({ foo: 1, key: K, bar: { baz: "secret-value" } }));
  assert.equal(r.positions.length, 0);
  assert.deepEqual(r.fields, ["vehicle", "foo", "bar", "bar.baz"]);
  assert.ok(!JSON.stringify(r.fields).includes("secret-value") && !JSON.stringify(r.fields).includes(K));
});

// ---- 3. where the key may come from ----
const body = JSON.stringify({ imei: "1", lat: 12.9, lon: 77.5 });
t("key: Authorization Bearer", () => assert.ok(run(BASE, body, { authorization: `Bearer ${K}` }).keys.includes(K)));
t("key: basic auth (password)", () => assert.ok(run(BASE, body, { authorization: "Basic " + btoa(`gps:${K}`) }).keys.includes(K)));
t("key: x-api-key", () => assert.ok(run(BASE, body, { "x-api-key": K }).keys.includes(K)));
t("key: end of the address", () => assert.ok(run(`${BASE}/${K}`, body).keys.includes(K)));
t("key: ?token= and ?api_key=", () => {
  assert.ok(run(`${BASE}?token=${K}`, body).keys.includes(K));
  assert.ok(run(`${BASE}?api_key=${K}`, body).keys.includes(K));
});
t("key: in the JSON body, and never stored", () => {
  const r = run(BASE, JSON.stringify({ key: K, imei: "1", lat: 12.9, lon: 77.5, note: K }));
  assert.ok(r.keys.includes(K));
  noKey(r.positions);
});
t("no key at all", () => assert.equal(run(BASE, body).keys.length, 0));
t("sameKey", () => {
  assert.equal(NEW.sameKey(K, K), true);
  assert.equal(NEW.sameKey(K, K + "x"), false);
  assert.equal(NEW.sameKey(K, K.replace("k", "K")), false);
});

// ---- 4. size and odd bodies ----
t("1000 positions at most from one request", () => {
  const many = Array.from({ length: 1500 }, (_, i) => ({ imei: "1", lat: 12.9, lon: 77.5 + i / 1e5 }));
  assert.equal(run(`${BASE}?key=${K}`, JSON.stringify(many)).positions.length, 1000);
});
t("broken JSON and XML give no position and no crash", () => {
  assert.equal(run(`${BASE}?key=${K}`, "{not json").positions.length, 0);
  assert.equal(run(`${BASE}?key=${K}`, "<pos><imei>1</imei></pos>", { "content-type": "text/xml" }).positions.length, 0);
});

console.log(fail === 0 ? `ALL ${pass} PASSED` : `${fail} FAILED, ${pass} passed`);
process.exit(fail === 0 ? 0 : 1);
