// crew-upload -- where the crew app (FIT Transport Crew) puts a photo: an
// odometer, a bill, a checklist item or an event (transport_35).
// POST { token, kind: odometer | bill | checklist | event, photo_uuid }
//   -> { status: OK, path, upload_token, signed_url, public_url }
//    | { status: SESSION_REVOKED | BAD_REQUEST | ERROR }.
// The crew token is checked by crew_upload_path (service_role only), which
// also says the path: <school>/<yyyy-mm>/<kind>/<photo_uuid>.jpg in the
// bucket transport-crew. The app then uploads the bytes to that path with the
// signed upload token (upsert: a retried upload replaces itself), and sends
// public_url with the record it belongs to; the record's call accepts only
// a link of its own school in that bucket.
// Deployed with verify_jwt = false: the app calls it with the publishable
// key; without a valid crew token nothing is signed.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const bucket = "transport-crew";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ status: "ERROR" }, 405);
  const url = Deno.env.get("SUPABASE_URL")!;
  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  try {
    const body = await req.json();
    const token = String(body.token ?? "").slice(0, 200);
    const kind = String(body.kind ?? "").slice(0, 20);
    const photoUuid = String(body.photo_uuid ?? "").slice(0, 40);
    const { data, error } = await db.rpc("crew_upload_path", { p_token: token, p_kind: kind, p_photo_uuid: photoUuid });
    if (error) throw new Error(error.message);
    const r = data as { status: string; path?: string };
    if (r.status !== "OK" || !r.path) return json({ status: r.status });
    const signed = await db.storage.from(bucket).createSignedUploadUrl(r.path, { upsert: true });
    if (signed.error || !signed.data) throw new Error(signed.error?.message ?? "no signed URL");
    return json({
      status: "OK",
      path: r.path,
      upload_token: signed.data.token,
      signed_url: signed.data.signedUrl,
      public_url: `${url}/storage/v1/object/public/${bucket}/${r.path}`,
    });
  } catch (e) {
    console.error("crew-upload:", (e as Error).message);
    return json({ status: "ERROR" }, 500);
  }
});
