// Firebase Cloud Messaging (HTTP v1) for the Edge Functions: an access
// token from the Firebase project's service account and one notification to
// one phone. Only standard web APIs (fetch, crypto.subtle, atob/btoa), so the
// check script (fcm_check.mts) runs the same code in Node.
//
// The service account is the Firebase project's key file (Project settings
// -> Service accounts -> Generate new private key), kept in the Supabase
// secret FCM_SERVICE_ACCOUNT -- the JSON as it is, or base64 of it.

export type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
};

export type PushMessage = {
  title: string;
  body: string;
  data?: Record<string, string>;
  channelId?: string;
};

export type SendResult = {
  ok: boolean;
  badToken: boolean; // Firebase no longer knows this phone: stop sending to it
  retry: boolean; // a passing problem (busy, server error): try again later
  error?: string;
};

const TOKEN_URI = "https://oauth2.googleapis.com/token";
const SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

/** The service account from the secret, or null when it is missing or not a key file. */
export function readServiceAccount(raw: string | null | undefined): ServiceAccount | null {
  if (!raw) return null;
  let text = raw.trim();
  if (!text.startsWith("{")) {
    try {
      text = atob(text);
    } catch {
      return null;
    }
  }
  try {
    const j = JSON.parse(text);
    if (typeof j?.project_id === "string" && typeof j?.client_email === "string" &&
        typeof j?.private_key === "string" && j.private_key.includes("PRIVATE KEY")) {
      return {
        project_id: j.project_id,
        client_email: j.client_email,
        private_key: j.private_key,
        token_uri: typeof j.token_uri === "string" ? j.token_uri : undefined,
      };
    }
  } catch {
    // not JSON
  }
  return null;
}

function b64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const b64urlText = (s: string) => b64url(new TextEncoder().encode(s));

function pemToDer(pem: string): Uint8Array {
  const body = pem
    .replace(/\\n/g, "\n")
    .replace(/-----BEGIN [^-]+-----/, "")
    .replace(/-----END [^-]+-----/, "")
    .replace(/\s+/g, "");
  const bin = atob(body);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

/** The signed request for an access token (RS256 JWT), valid for an hour from nowSec. */
export async function signedJwt(sa: ServiceAccount, nowSec: number): Promise<string> {
  const header = { alg: "RS256", typ: "JWT" };
  const claims = {
    iss: sa.client_email,
    scope: SCOPE,
    aud: sa.token_uri ?? TOKEN_URI,
    iat: nowSec,
    exp: nowSec + 3600,
  };
  const input = `${b64urlText(JSON.stringify(header))}.${b64urlText(JSON.stringify(claims))}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(sa.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(input)));
  return `${input}.${b64url(sig)}`;
}

let cached: { token: string; exp: number; email: string } | null = null;

/** An access token for FCM, kept until a minute before it runs out. */
export async function accessToken(sa: ServiceAccount, fetchFn: typeof fetch = fetch): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.email === sa.client_email && cached.exp - 60 > now) return cached.token;
  const res = await fetchFn(sa.token_uri ?? TOKEN_URI, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: await signedJwt(sa, now),
    }).toString(),
  });
  const j = await res.json().catch(() => ({}));
  if (!res.ok || typeof j?.access_token !== "string") {
    throw new Error(`Firebase sign-in failed (${res.status}): ${j?.error_description ?? j?.error ?? "no token"}`);
  }
  cached = { token: j.access_token, exp: now + (Number(j.expires_in) || 3600), email: sa.client_email };
  return cached.token;
}

/** What an FCM error answer means for this phone and this message. */
export function classify(status: number, body: unknown): SendResult {
  // deno-lint-ignore no-explicit-any
  const err = (body as any)?.error ?? {};
  // deno-lint-ignore no-explicit-any
  const details: any[] = Array.isArray(err.details) ? err.details : [];
  const code: string = details.find((d) => typeof d?.errorCode === "string")?.errorCode ?? err.status ?? "";
  const message: string = typeof err.message === "string" ? err.message : "";
  const error = `${status} ${code} ${message}`.trim();
  const badToken = status === 404 || code === "UNREGISTERED" || code === "SENDER_ID_MISMATCH" ||
    (status === 400 && /registration token/i.test(message));
  const retry = !badToken && (status === 429 || status >= 500 || code === "UNAVAILABLE" || code === "INTERNAL" ||
    code === "QUOTA_EXCEEDED");
  return { ok: false, badToken, retry, error };
}

/** The FCM request body for one phone (a notification Android shows even when the app is closed). */
export function fcmBody(fcmToken: string, msg: PushMessage) {
  return {
    message: {
      token: fcmToken,
      notification: { title: msg.title, body: msg.body },
      data: msg.data ?? {},
      android: {
        priority: "HIGH",
        notification: { channel_id: msg.channelId ?? "realtime_notifications", sound: "default" },
      },
    },
  };
}

/** Send one notification to one phone. */
export async function sendToPhone(
  sa: ServiceAccount,
  token: string,
  fcmToken: string,
  msg: PushMessage,
  fetchFn: typeof fetch = fetch,
): Promise<SendResult> {
  try {
    const res = await fetchFn(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify(fcmBody(fcmToken, msg)),
    });
    if (res.ok) return { ok: true, badToken: false, retry: false };
    return classify(res.status, await res.json().catch(() => ({})));
  } catch (e) {
    return { ok: false, badToken: false, retry: true, error: `network: ${String(e)}` };
  }
}
