// Supabase Edge Function: complete-account-deletion (t248; t295 adds self-service)
// Two ways in, both with the caller's own Bearer token (verify_jwt = true):
//   A) Support:      POST { request_id, support_note? }        -> deletes the account that filed that request.
//   B) Self-service: POST { self: true, confirm: "DELETE" }    -> deletes the caller's OWN account now (t295, audit M5,
//      App Store guideline 5.1.1(v)). A deletion request is recorded first so the audit trail is the same as path A.
// Path B needs the DB change in docs/db/t295_self_service_account_deletion.sql (lets the service role run the scrub).
// 1. Confirms the caller is an active Support user (public.current_user_is_support, evaluated with the caller's own JWT).
// 2. Runs public.support_complete_account_deletion as the caller (scrubs personal data, de-identifies retained
//    financial rows, closes the request; audited under the Support user's id).
// 3. Deletes the person's uploaded files (listing-images/<uid>/..., member-images/<uid>/...) and their event_images rows.
// 4. Deletes the login with the Admin API (service role from env, never client-side). Foreign keys then
//    null out the user id on retained financial rows (kept 7 years for NZ tax) and cascade-delete purely personal rows.
// Safe to re-run for the same request if a later step failed.
import { createClient } from "npm:@supabase/supabase-js@2";

const ALLOWED_ORIGINS = ["https://coastcalendar.nz", "https://www.coastcalendar.nz", "http://localhost:3001"];
const BUCKETS = ["listing-images", "member-images"];
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function cors(origin: string | null) {
  const o = origin && ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0];
  return { "Access-Control-Allow-Origin": o, "Vary": "Origin", "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
}

// deno-lint-ignore no-explicit-any
async function listAll(admin: any, bucket: string, prefix: string, depth = 0): Promise<string[]> {
  if (depth > 4) return [];
  const out: string[] = [];
  for (let offset = 0; ; offset += 100) {
    const { data, error } = await admin.storage.from(bucket).list(prefix, { limit: 100, offset });
    if (error) throw new Error(`list ${bucket} failed`);
    if (!data || data.length === 0) break;
    for (const item of data) {
      const path = `${prefix}/${item.name}`;
      if (item.id === null) out.push(...await listAll(admin, bucket, path, depth + 1)); // folder
      else out.push(path);
    }
    if (data.length < 100) break;
  }
  return out;
}

Deno.serve(async (req) => {
  const headers = { ...cors(req.headers.get("origin")), "Content-Type": "application/json" };
  const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers });
  try {
    if (req.method === "OPTIONS") return new Response(null, { headers });
    if (req.method !== "POST") return reply(405, { error: "POST only" });

    const auth = req.headers.get("Authorization") ?? "";
    const url = Deno.env.get("SUPABASE_URL")!;
    const userClient = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
    const { data: { user } } = await userClient.auth.getUser();
    if (!user) return reply(401, { error: "Sign in first." });

    const body = await req.json().catch(() => ({}));
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });
    const isSelf = body?.self === true;

    let requestId: string;
    let note: string | null;
    let target: string;
    if (isSelf) {
      // Path B: the signed-in person deletes their own account. The typed confirmation guards against accidental calls.
      if (body?.confirm !== "DELETE") return reply(400, { error: "Confirm by typing DELETE." });
      target = user.id;
      const { data: targetSupport } = await admin.from("support_users").select("user_id").eq("user_id", target).maybeSingle();
      if (targetSupport) return reply(400, { error: "Support accounts can't be deleted here. Ask another Support person." });
      const { data: created, error: createError } = await admin.from("support_requests").insert({
        submitted_by: target,
        topic: "Account deletion",
        message: "Self-service account deletion from the app.",
        status: "open",
      }).select("id").single();
      if (createError || !created) throw new Error("could not record the deletion request");
      requestId = created.id as string;
      note = "Self-service account deletion completed by the account holder.";
    } else {
      // Path A: Support completes a deletion request someone sent.
      const { data: isSupport, error: supportError } = await userClient.rpc("current_user_is_support");
      if (supportError || isSupport !== true) return reply(403, { error: "Support only." });
      requestId = String(body?.request_id ?? "");
      note = typeof body?.support_note === "string" ? body.support_note.slice(0, 1000) : null;
      if (!UUID_RE.test(requestId)) return reply(400, { error: "request_id required." });
      const { data: request } = await admin.from("support_requests").select("id, topic, submitted_by").eq("id", requestId).maybeSingle();
      if (!request) return reply(404, { error: "Request not found." });
      if (!String(request.topic ?? "").toLowerCase().includes("deletion")) return reply(400, { error: "Not an account deletion request." });
      const requestTarget = request.submitted_by as string | null;
      if (!requestTarget) return reply(409, { error: "This request's account has already been deleted." });
      if (requestTarget === user.id) return reply(400, { error: "Support can't delete their own account here." });
      const { data: targetSupport } = await admin.from("support_users").select("user_id").eq("user_id", requestTarget).maybeSingle();
      if (targetSupport) return reply(400, { error: "Remove Support access before deleting this account." });
      target = requestTarget;
    }

    // Step 1b (t253): stop billing first. A deleted account must never keep being charged.
    // Stripe subscriptions are cancelled now (no proration, no final invoice). Apple subscriptions
    // can only be cancelled by the person in their Apple ID settings; the app tells them so.
    const { data: ownedProfiles } = await admin.from("business_profiles").select("id").eq("owner_user_id", target);
    const profileIds = (ownedProfiles ?? []).map((p: { id: string }) => p.id);
    if (profileIds.length) {
      const { data: subs, error: subsError } = await admin.from("business_subscriptions")
        .select("id, stripe_subscription_id, status")
        .in("business_profile_id", profileIds)
        .eq("provider", "stripe")
        .in("status", ["pending", "trialing", "active", "grace_period", "past_due"]);
      if (subsError) throw new Error("subscription lookup failed");
      const stripeKey = Deno.env.get("STRIPE_SECRET_KEY");
      for (const sub of subs ?? []) {
        if (!sub.stripe_subscription_id) continue;
        if (!stripeKey) return reply(502, { error: "Billing could not be cancelled, so nothing was deleted. Try again later." });
        const res = await fetch(`https://api.stripe.com/v1/subscriptions/${encodeURIComponent(sub.stripe_subscription_id)}`, {
          method: "DELETE",
          headers: { Authorization: `Bearer ${stripeKey}`, "Content-Type": "application/x-www-form-urlencoded" },
          body: "invoice_now=false&prorate=false",
        });
        // 404 = already gone at Stripe; anything else non-2xx stops before any data is touched.
        if (!res.ok && res.status !== 404) {
          console.error("complete-account-deletion: stripe cancel failed", { status: res.status });
          return reply(502, { error: "Billing could not be cancelled, so nothing was deleted. Try again later." });
        }
        await admin.from("business_subscriptions").update({ status: "cancelled", updated_at: new Date().toISOString() }).eq("id", sub.id);
      }
    }

    // Step 2: scrub + de-identify. Support runs it as themselves (the RPC re-checks Support); self-service runs it
    // with the service role (allowed by the t295 DB change), after the checks above pinned the target to the caller.
    const scrubClient = isSelf ? admin : userClient;
    const { error: rpcError } = await scrubClient.rpc("support_complete_account_deletion", { p_request_id: requestId, p_support_note: note });
    if (rpcError) return reply(400, { error: "Could not complete deletion.", detail: rpcError.message });

    // Step 3: personal files.
    let filesRemoved = 0;
    for (const bucket of BUCKETS) {
      const paths = await listAll(admin, bucket, target);
      for (let i = 0; i < paths.length; i += 100) {
        const { error } = await admin.storage.from(bucket).remove(paths.slice(i, i + 100));
        if (error) throw new Error(`remove ${bucket} failed`);
        filesRemoved += Math.min(100, paths.length - i);
      }
    }
    const { error: imgError } = await admin.from("event_images").delete().eq("uploaded_by", target);
    if (imgError) throw new Error("event_images cleanup failed");

    // Step 4: the login itself (hard delete).
    const { error: delError } = await admin.auth.admin.deleteUser(target, false);
    if (delError) throw new Error(`auth delete failed: ${delError.message}`);

    console.log("complete-account-deletion done", { request_id: requestId, files_removed: filesRemoved, self: isSelf });
    return reply(200, { ok: true, request_id: requestId, files_removed: filesRemoved, login_deleted: true });
  } catch (e) {
    console.error("complete-account-deletion failed", e instanceof Error ? e.message : String(e));
    return reply(500, { error: "Deletion did not finish. It is safe to try again." });
  }
});
