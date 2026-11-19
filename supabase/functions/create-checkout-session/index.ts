// DRAFT — not deployed. Supabase Edge Function: create-checkout-session
// POST { plan_id, business_profile_id, return_url } with the user's Bearer token.
// Creates a Stripe Checkout Session (subscription) for an APPROVED profile owned by the caller.
import Stripe from "npm:stripe@16";
import { createClient } from "npm:@supabase/supabase-js@2";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY")!, { apiVersion: "2024-06-20", httpClient: Stripe.createFetchHttpClient() });
const PRICE_BY_PLAN: Record<string, string | undefined> = {
  local_business: Deno.env.get("STRIPE_PRICE_LOCAL_BUSINESS"), // NZD $19/month
  growth: Deno.env.get("STRIPE_PRICE_GROWTH"),                 // NZD $49/month
  sponsor: Deno.env.get("STRIPE_PRICE_SPONSOR"),               // NZD $149/month (Community Partner)
};
// stripe4: secrets may hold a product id (prod_…). Resolve to its monthly recurring price; cache per instance.
const resolvedPrice = new Map<string, string>();
async function resolvePrice(configured: string): Promise<string> {
  if (!configured.startsWith("prod_")) return configured;
  const hit = resolvedPrice.get(configured);
  if (hit) return hit;
  const isMonthly = (p: Stripe.Price) => p.active && p.type === "recurring" && p.recurring?.interval === "month" && (p.recurring?.interval_count ?? 1) === 1;
  let price: string | null = null;
  const product = await stripe.products.retrieve(configured, { expand: ["default_price"] });
  const dp = product.default_price;
  if (dp && typeof dp !== "string" && isMonthly(dp)) price = dp.id;
  if (!price) {
    const list = await stripe.prices.list({ product: configured, active: true, type: "recurring", limit: 100 });
    price = list.data.find(isMonthly)?.id ?? null;
  }
  if (!price) throw new Error("No active monthly price is set up for this plan in Stripe.");
  resolvedPrice.set(configured, price);
  return price;
}
const ALLOWED_ORIGINS = ["https://coastcalendar.nz", "https://www.coastcalendar.nz", "http://localhost:3001"];

function cors(origin: string | null) {
  const o = origin && ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0];
  return { "Access-Control-Allow-Origin": o, "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
}

Deno.serve(async (req) => {
  const headers = { ...cors(req.headers.get("origin")), "Content-Type": "application/json" };
  try {
    return await handle(req, headers);
  } catch (e) {
    // stripe2: never let an exception escape without CORS headers (Safari shows "Load failed").
    console.error("create-checkout-session failed", e instanceof Error ? e.message : String(e));
    const msg = e instanceof Error ? e.message : "Checkout failed.";
    return new Response(JSON.stringify({ error: msg }), { status: 500, headers });
  }
});

async function handle(req: Request, headers: Record<string, string>): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST only" }), { status: 405, headers });

  const auth = req.headers.get("Authorization") ?? "";
  const userClient = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } } });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return new Response(JSON.stringify({ error: "Sign in first." }), { status: 401, headers });

  const { plan_id, business_profile_id, return_url } = await req.json();
  const configuredPrice = PRICE_BY_PLAN[plan_id];
  if (!configuredPrice) return new Response(JSON.stringify({ error: "Unknown plan." }), { status: 400, headers });

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: profile } = await admin.from("business_profiles").select("id, owner_user_id, status, contact_email, stripe_customer_id").eq("id", business_profile_id).maybeSingle();
  if (!profile || profile.owner_user_id !== user.id) return new Response(JSON.stringify({ error: "You don't manage this organisation." }), { status: 403, headers });
  if (profile.status !== "approved") return new Response(JSON.stringify({ error: "Support must approve the organisation before payment." }), { status: 409, headers });

  const price = await resolvePrice(configuredPrice);
  const base = ALLOWED_ORIGINS.includes(String(return_url)) ? String(return_url) : ALLOWED_ORIGINS[0];
  const session = await stripe.checkout.sessions.create({
    mode: "subscription",
    line_items: [{ price, quantity: 1 }],
    customer: profile.stripe_customer_id ?? undefined,
    customer_email: profile.stripe_customer_id ? undefined : (profile.contact_email ?? user.email ?? undefined),
    client_reference_id: profile.id,
    metadata: { business_profile_id: profile.id, plan_id, owner_user_id: user.id },
    subscription_data: { metadata: { business_profile_id: profile.id, plan_id, owner_user_id: user.id } },
    success_url: `${base}/?checkout=success`,
    cancel_url: `${base}/?checkout=cancelled`,
  });
  return new Response(JSON.stringify({ url: session.url }), { headers });
}
