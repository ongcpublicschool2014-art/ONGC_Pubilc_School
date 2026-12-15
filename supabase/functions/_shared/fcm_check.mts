// Checks of fcm.ts (2026-12-11): the service account is read as JSON or
// base64, the access-token request is a JWT Google can verify (signed with
// the key, RS256, the FCM scope, an hour), the token is kept, the phone
// message is right, and Firebase's error answers are understood.
// No network: fetch is replaced. Run from the project folder (Node 22.18 or later):
//   node supabase/functions/_shared/fcm_check.mts
import assert from "node:assert/strict";
import { generateKeyPairSync, createVerify } from "node:crypto";
import * as F from "./fcm.ts";

const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
const pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
const keyFile = {
  type: "service_account",
  project_id: "fit-school-test",
  private_key_id: "x",
  private_key: pem,
  client_email: "firebase-adminsdk@fit-school-test.iam.gserviceaccount.com",
  token_uri: "https://oauth2.googleapis.com/token",
};

// 1. the secret: JSON, base64, or nothing usable
const sa = F.readServiceAccount(JSON.stringify(keyFile));
assert.ok(sa);
assert.equal(sa!.project_id, "fit-school-test");
assert.deepEqual(F.readServiceAccount(Buffer.from(JSON.stringify(keyFile)).toString("base64")), sa);
assert.equal(F.readServiceAccount(""), null);
assert.equal(F.readServiceAccount(undefined), null);
assert.equal(F.readServiceAccount("{not json"), null);
assert.equal(F.readServiceAccount(JSON.stringify({ project_id: "p" })), null);
// a key with its line breaks written as \n (one line in an .env file)
assert.ok(F.readServiceAccount(JSON.stringify({ ...keyFile, private_key: pem.replace(/\n/g, "\\n") })));

// 2. the signed request
const now = 1_765_000_000;
const jwt = await F.signedJwt(sa!, now);
const [h, c, s] = jwt.split(".");
const dec = (x: string) => JSON.parse(Buffer.from(x, "base64url").toString());
assert.deepEqual(dec(h), { alg: "RS256", typ: "JWT" });
assert.deepEqual(dec(c), {
  iss: keyFile.client_email,
  scope: "https://www.googleapis.com/auth/firebase.messaging",
  aud: "https://oauth2.googleapis.com/token",
  iat: now,
  exp: now + 3600,
});
const v = createVerify("RSA-SHA256");
v.update(`${h}.${c}`);
assert.ok(v.verify(publicKey, Buffer.from(s, "base64url")), "signature verifies with the public key");
// the escaped-key form signs too
const sa2 = F.readServiceAccount(JSON.stringify({ ...keyFile, private_key: pem.replace(/\n/g, "\\n") }))!;
assert.equal((await F.signedJwt(sa2, now)).split(".").length, 3);

// 3. the access token: asked for once, then kept
let asked = 0;
const fakeFetch = (async (url: string, init: RequestInit) => {
  asked++;
  assert.equal(url, "https://oauth2.googleapis.com/token");
  const body = new URLSearchParams(String(init.body));
  assert.equal(body.get("grant_type"), "urn:ietf:params:oauth:grant-type:jwt-bearer");
  assert.equal(body.get("assertion")!.split(".").length, 3);
  return new Response(JSON.stringify({ access_token: "ya29.test", expires_in: 3599 }), { status: 200 });
}) as unknown as typeof fetch;
assert.equal(await F.accessToken(sa!, fakeFetch), "ya29.test");
assert.equal(await F.accessToken(sa!, fakeFetch), "ya29.test");
assert.equal(asked, 1);

// 4. the message for one phone
const sent: { url: string; auth: string; body: unknown }[] = [];
const fcmFetch = (async (url: string, init: RequestInit) => {
  sent.push({ url, auth: (init.headers as Record<string, string>).Authorization, body: JSON.parse(String(init.body)) });
  return new Response("{}", { status: 200 });
}) as unknown as typeof fetch;
const ok = await F.sendToPhone(sa!, "ya29.test", "phone-token-1", {
  title: "School bus",
  body: "MANOJ boarded school bus 1 at KOLUMAM at 08:05 AM.",
  data: { type: "transport", event: "BOARDED", stu_id: "683" },
}, fcmFetch);
assert.deepEqual(ok, { ok: true, badToken: false, retry: false });
assert.equal(sent[0].url, "https://fcm.googleapis.com/v1/projects/fit-school-test/messages:send");
assert.equal(sent[0].auth, "Bearer ya29.test");
assert.deepEqual(sent[0].body, {
  message: {
    token: "phone-token-1",
    notification: { title: "School bus", body: "MANOJ boarded school bus 1 at KOLUMAM at 08:05 AM." },
    data: { type: "transport", event: "BOARDED", stu_id: "683" },
    android: { priority: "HIGH", notification: { channel_id: "realtime_notifications", sound: "default" } },
  },
});

// 5. Firebase's answers
const fcmError = (status: number, code: string, message = "") => ({
  error: { code: status, message, status: code, details: [{ "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", errorCode: code }] },
});
assert.deepEqual(F.classify(404, fcmError(404, "UNREGISTERED", "Requested entity was not found.")).badToken, true);
assert.deepEqual(F.classify(400, { error: { status: "INVALID_ARGUMENT", message: "The registration token is not a valid FCM registration token" } }).badToken, true);
assert.deepEqual(F.classify(400, fcmError(400, "INVALID_ARGUMENT", "Invalid JSON payload")).badToken, false);
assert.deepEqual(F.classify(403, fcmError(403, "SENDER_ID_MISMATCH")).badToken, true);
assert.deepEqual(F.classify(429, fcmError(429, "QUOTA_EXCEEDED")).retry, true);
assert.deepEqual(F.classify(503, fcmError(503, "UNAVAILABLE")).retry, true);
assert.deepEqual(F.classify(500, {}).retry, true);
assert.deepEqual(F.classify(401, { error: { status: "UNAUTHENTICATED" } }), { ok: false, badToken: false, retry: false, error: "401 UNAUTHENTICATED" });
const down = await F.sendToPhone(sa!, "t", "p", { title: "a", body: "b" }, (async () => { throw new Error("offline"); }) as unknown as typeof fetch);
assert.equal(down.retry, true);
const gone = await F.sendToPhone(sa!, "t", "p", { title: "a", body: "b" },
  (async () => new Response(JSON.stringify(fcmError(404, "UNREGISTERED")), { status: 404 })) as unknown as typeof fetch);
assert.equal(gone.badToken, true);

console.log("fcm.ts: all checks passed");
