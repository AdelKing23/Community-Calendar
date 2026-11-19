// Supabase Edge Function: create-portal-session (launch1)
// POST { business_profile_id, return_url } with the user's Bearer token.
// Returns { url } for a Stripe Billing Portal session (cancel / update card) for the org's Stripe customer.
import Stripe from "npm:stripe@16";
import { createClient } from "npm:@supabase/supabase-js@2";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY")!, { apiVersion: "2024-06-20", httpClient: Stripe.createFetchHttpClient() });
const ALLOWED_ORIGINS = ["https://coastcalendar.nz", "https://www.coastcalendar.nz", "http://localhost:3001"];

function cors(origin: string | null) {
  const o = origin && ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0];
  return { "Access-Control-Allow-Origin": o, "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
}

Deno.serve(async (req) => {
  const headers = { ...cors(req.headers.get("origin")), "Content-Type": "application/json" };
  try {
    if (req.method === "OPTIONS") return new Response(null, { headers });
    if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST only" }), { status: 405, headers });

    const auth = req.headers.get("Authorization") ?? "";
    const userClient = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } } });
    const { data: { user } } = await userClient.auth.getUser();
    if (!user) return new Response(JSON.stringify({ error: "Sign in first." }), { status: 401, headers });

    const { business_profile_id, return_url } = await req.json();
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: profile } = await admin.from("business_profiles").select("id, owner_user_id, stripe_customer_id").eq("id", business_profile_id).maybeSingle();
    if (!profile || profile.owner_user_id !== user.id) return new Response(JSON.stringify({ error: "You don't manage this organisation." }), { status: 403, headers });

    let customer = profile.stripe_customer_id as string | null;
    if (!customer) {
      const { data: sub } = await admin.from("business_subscriptions").select("stripe_customer_id").eq("business_profile_id", profile.id).eq("provider", "stripe").not("stripe_customer_id", "is", null).order("created_at", { ascending: false }).limit(1).maybeSingle();
      customer = sub?.stripe_customer_id ?? null;
    }
    if (!customer) return new Response(JSON.stringify({ error: "No card subscription found for this organisation." }), { status: 404, headers });

    const base = ALLOWED_ORIGINS.includes(String(return_url)) ? String(return_url) : ALLOWED_ORIGINS[0];
    const session = await stripe.billingPortal.sessions.create({ customer, return_url: `${base}/?billing=return` });
    return new Response(JSON.stringify({ url: session.url }), { headers });
  } catch (e) {
    console.error("create-portal-session failed", e instanceof Error ? e.message : String(e));
    return new Response(JSON.stringify({ error: e instanceof Error ? e.message : "Could not open billing." }), { status: 500, headers });
  }
});
