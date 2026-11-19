// LIVE (v5 deployed). Supabase Edge Function: stripe-webhook (deploy with --no-verify-jwt; Stripe signs instead).
// Upserts business_subscriptions from Stripe subscription events. Apple rows (provider='apple') are untouched.
import Stripe from "npm:stripe@16";
import { createClient } from "npm:@supabase/supabase-js@2";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY")!, { apiVersion: "2024-06-20", httpClient: Stripe.createFetchHttpClient() });
const cryptoProvider = Stripe.createSubtleCryptoProvider();
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

// stripe5: fill every NOT NULL column + respect CHECK constraints (mirrors iOS BusinessSubscriptionPlan).
const PLAN_META: Record<string, { product: string; limit: number; rank: number }> = {
  local_business: { product: "communitycalendar.business.local.monthly", limit: 1, rank: 10 },
  growth: { product: "communitycalendar.business.growth.monthly", limit: 4, rank: 20 },
  sponsor: { product: "communitycalendar.business.sponsor.monthly", limit: 8, rank: 30 },
};
function mapStatus(s: string): string {
  switch (s) {
    case "active": return "active";
    case "trialing": return "trialing";
    case "past_due": return "past_due";
    case "canceled": return "cancelled";
    case "incomplete": return "pending";
    default: return "expired"; // unpaid, incomplete_expired, paused
  }
}

async function upsertFromSubscription(sub: Stripe.Subscription) {
  const profileId = sub.metadata?.business_profile_id;
  const planId = sub.metadata?.plan_id;
  const meta = planId ? PLAN_META[planId] : undefined;
  if (!profileId || !planId || !meta) { console.error("stripe-webhook: missing/unknown metadata", sub.id); return; }
  // t253: the profile row is the authority for ownership (metadata can be stale). After an account
  // deletion the owner is gone (null) and the profile is archived: still record the billing state
  // de-identified, never fail (a 500 would make Stripe retry for days).
  const { data: profile } = await admin.from("business_profiles").select("owner_user_id, status").eq("id", profileId).maybeSingle();
  if (!profile) { console.error("stripe-webhook: unknown profile", sub.id); return; }
  const ownerId: string | null = profile.owner_user_id ?? null;
  const { error } = await admin.from("business_subscriptions").upsert({
    business_profile_id: profileId,
    owner_user_id: ownerId,
    plan_id: planId,
    product_id: meta.product,
    active_listing_limit: meta.limit,
    placement_rank: meta.rank,
    status: mapStatus(sub.status),
    provider: "stripe",
    stripe_customer_id: String(sub.customer),
    stripe_subscription_id: sub.id,
    current_period_start: new Date(sub.current_period_start * 1000).toISOString(),
    current_period_end: new Date(sub.current_period_end * 1000).toISOString(),
    updated_at: new Date().toISOString(),
  }, { onConflict: "stripe_subscription_id" });
  if (error) throw new Error(`business_subscriptions upsert failed: ${error.message}`);
  if (!ownerId) return; // deleted account: do not re-link a customer id to the archived profile
  const { error: pErr } = await admin.from("business_profiles").update({ stripe_customer_id: String(sub.customer) }).eq("id", profileId);
  if (pErr) console.error("stripe-webhook: profile customer update failed", pErr.message);
}

Deno.serve(async (req) => {
  const sig = req.headers.get("stripe-signature");
  const body = await req.text();
  let event: Stripe.Event;
  try {
    event = await stripe.webhooks.constructEventAsync(body, sig!, Deno.env.get("STRIPE_WEBHOOK_SECRET")!, undefined, cryptoProvider);
  } catch {
    return new Response("bad signature", { status: 400 });
  }
  try {
  switch (event.type) {
    case "checkout.session.completed": {
      const s = event.data.object as Stripe.Checkout.Session;
      if (s.subscription) await upsertFromSubscription(await stripe.subscriptions.retrieve(String(s.subscription)));
      break;
    }
    case "customer.subscription.created":
    case "customer.subscription.updated":
    case "customer.subscription.deleted": {
      // t253: Stripe does not guarantee event order. Re-read the subscription so a late, stale
      // event can never flip a cancelled/past_due subscription back to active.
      const evSub = event.data.object as Stripe.Subscription;
      let fresh: Stripe.Subscription = evSub;
      try { fresh = await stripe.subscriptions.retrieve(evSub.id); } catch (e) {
        if (event.type !== "customer.subscription.deleted") throw e; // deleted subs may 404; payload is final
      }
      await upsertFromSubscription(fresh);
      break;
    }
  }
  } catch (e) {
    // stripe5: non-2xx so Stripe retries.
    console.error("stripe-webhook failed", event.type, e instanceof Error ? e.message : String(e));
    return new Response(JSON.stringify({ error: "processing failed" }), { status: 500, headers: { "Content-Type": "application/json" } });
  }
  return new Response(JSON.stringify({ received: true }), { headers: { "Content-Type": "application/json" } });
});
