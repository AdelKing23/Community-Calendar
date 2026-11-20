// t302: storage-orphan-cleanup. Removes photos left unused after a listing/org edit was decided, via the Storage API.
// Safety: candidates come only from public.storage_orphan_candidates() (>= 7-day grace, edit-related, mentioned nowhere
// in public tables). Each photo is re-checked right before removal. Max 100 per run. Default mode is a dry run;
// removal happens only when the body says {"mode":"delete"}. Every outcome is written to public.storage_cleanup_log.
// Caller must send x-push-dispatch-secret (same Vault secret as push; compared in the database, never read here).
import { createClient } from "npm:@supabase/supabase-js@2";

const MAX_PER_RUN = 100;

Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const supabaseURL = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseURL || !serviceRoleKey) return Response.json({ error: "Missing Supabase settings" }, { status: 500 });
  const supabase = createClient(supabaseURL, serviceRoleKey, { auth: { persistSession: false } });

  const provided = request.headers.get("x-push-dispatch-secret") ?? "";
  const envSecret = Deno.env.get("PUSH_DISPATCH_SECRET") ?? "";
  let allowed = envSecret !== "" && provided === envSecret;
  if (!allowed && provided) {
    const { data } = await supabase.rpc("push_dispatch_secret_matches", { p_secret: provided });
    allowed = data === true;
  }
  if (!allowed) return Response.json({ error: "Forbidden" }, { status: 403 });

  let mode = "dry_run";
  try { const body = await request.json(); if (body?.mode === "delete") mode = "delete"; } catch { /* default dry run */ }

  if (mode === "dry_run") {
    const { data, error } = await supabase.rpc("storage_cleanup_dry_run", { p_grace: "7 days" });
    if (error) return Response.json({ error: error.message }, { status: 500 });
    return Response.json({ mode, result: data });
  }

  const { data: candidates, error } = await supabase.rpc("storage_orphan_candidates", { p_grace: "7 days" });
  if (error) return Response.json({ error: error.message }, { status: 500 });
  const runID = crypto.randomUUID();
  let removed = 0, failed = 0, skipped = 0;
  for (const item of (candidates ?? []).slice(0, MAX_PER_RUN) as { bucket_id: string; object_name: string }[]) {
    // Re-check this one photo immediately before removing it.
    const { data: still } = await supabase.rpc("storage_orphan_candidates", { p_grace: "7 days" });
    const stillEligible = (still ?? []).some((row: { bucket_id: string; object_name: string }) => row.bucket_id === item.bucket_id && row.object_name === item.object_name);
    if (!stillEligible) {
      skipped++;
      await supabase.rpc("storage_cleanup_record", { p_run_id: runID, p_bucket: item.bucket_id, p_name: item.object_name, p_outcome: "skipped", p_error: "no longer eligible" });
      continue;
    }
    const { error: removeError } = await supabase.storage.from(item.bucket_id).remove([item.object_name]);
    if (removeError) failed++; else removed++;
    await supabase.rpc("storage_cleanup_record", { p_run_id: runID, p_bucket: item.bucket_id, p_name: item.object_name, p_outcome: removeError ? "failed" : "removed", p_error: removeError?.message ?? null });
  }
  if (!candidates?.length) {
    await supabase.rpc("storage_cleanup_record", { p_run_id: runID, p_bucket: "-", p_name: "-", p_outcome: "skipped", p_error: "nothing eligible" });
  }
  return Response.json({ mode, runID, removed, failed, skipped });
});
