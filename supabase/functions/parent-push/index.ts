// parent-push -- sends the parent app's bus alerts to the parents' phones
// (Firebase Cloud Messaging), even when the app is closed.
// POST (no body) -> { status: OK | NOT_SET | ERROR, sent, failed, error? }.
//
// The alerts are made in the database (transport_42): the bus started, the
// bus is near the stop, the child boarded / got off / reached school / did
// not board. Each is queued in public.push_queue for the phones of the
// child's parents (public.push_device, signed up by the parent app). This
// function takes what is due (push_claim), sends it, and records the result
// (push_done); phones Firebase no longer knows are taken off.
//
// Called by the crew app after it saves a mark, a start, a stop reached or
// positions, and every minute while a trip runs (the bus-near alerts are
// made once a minute by pg_cron). Deployed with verify_jwt = false: it reads
// no input and only sends alerts already queued to the phones they are for.
// Needs the secret FCM_SERVICE_ACCOUNT (the Firebase key file); without it
// the alerts wait in the queue (NOT_SET) and are dropped after an hour.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { accessToken, readServiceAccount, sendToPhone } from "../_shared/fcm.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

type Item = {
  push_id: number;
  title: string;
  body: string;
  tokens: string[];
  data: Record<string, string>;
};

const BATCH = 50;
const ROUNDS = 4;

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ status: "ERROR" }, 405);

  const sa = readServiceAccount(Deno.env.get("FCM_SERVICE_ACCOUNT"));
  if (!sa) return json({ status: "NOT_SET", sent: 0, failed: 0 });

  let token: string;
  try {
    token = await accessToken(sa);
  } catch (e) {
    console.error("parent-push: Firebase sign-in", e);
    return json({ status: "ERROR", sent: 0, failed: 0, error: "Firebase sign-in failed" });
  }

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  let sent = 0;
  let failed = 0;

  for (let round = 0; round < ROUNDS; round++) {
    const { data, error } = await db.rpc("push_claim", { p_limit: BATCH });
    if (error) {
      console.error("parent-push: push_claim", error.message);
      return json({ status: "ERROR", sent, failed, error: "Could not read the alerts" }, 500);
    }
    const items = (Array.isArray(data) ? data : []) as Item[];
    if (items.length === 0) break;

    const results = await Promise.all(items.map(async (it) => {
      let ok = 0;
      let retry = false;
      let lastError = "";
      const bad: string[] = [];
      for (const t of it.tokens ?? []) {
        const r = await sendToPhone(sa, token, t, { title: it.title, body: it.body, data: it.data });
        if (r.ok) {
          ok++;
        } else {
          if (r.badToken) bad.push(t);
          if (r.retry) retry = true;
          lastError = r.error ?? lastError;
        }
      }
      return { push_id: it.push_id, sent: ok, retry: ok === 0 && retry, error: ok > 0 ? null : lastError, bad_tokens: bad };
    }));

    const done = await db.rpc("push_done", { p_results: results });
    if (done.error) console.error("parent-push: push_done", done.error.message);
    sent += results.filter((r) => r.sent > 0).length;
    failed += results.filter((r) => r.sent === 0).length;
    if (items.length < BATCH) break;
  }

  return json({ status: "OK", sent, failed });
});
