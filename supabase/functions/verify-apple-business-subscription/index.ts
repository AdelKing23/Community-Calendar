import { createClient } from "npm:@supabase/supabase-js@2";

type SubscriptionRequest = {
  business_profile_id: string;
  transaction_id: string;
  product_id: string;
  signed_transaction_jws?: string;
};

type AppleTransactionClaims = {
  transactionId?: string;
  originalTransactionId?: string;
  bundleId?: string;
  productId?: string;
  appAccountToken?: string;
  environment?: string;
  purchaseDate?: number;
  expiresDate?: number;
  revocationDate?: number;
};

type AppleRenewalClaims = {
  autoRenewProductId?: string;
  autoRenewStatus?: number;
  expirationIntent?: number;
  gracePeriodExpiresDate?: number;
  productId?: string;
  recentSubscriptionStartDate?: number;
  renewalDate?: number;
};

type AppleSubscriptionStatusResponse = {
  bundleId?: string;
  environment?: string;
  data?: Array<{
    subscriptionGroupIdentifier?: string;
    lastTransactions?: AppleSubscriptionStatusItem[];
  }>;
};

type AppleSubscriptionStatusItem = {
  originalTransactionId?: string;
  status?: number;
  signedTransactionInfo?: string;
  signedRenewalInfo?: string;
};

type VerifiedAppleSubscriptionState = {
  appleStatus: number;
  subscriptionStatus: string;
  transaction: AppleTransactionClaims;
  renewal: AppleRenewalClaims;
  currentPeriodStart: string | null;
  currentPeriodEnd: string | null;
  accessEndsAt: string | null;
};

const productAllowlist = new Set([
  "communitycalendar.business.local.monthly",
  "communitycalendar.business.growth.monthly",
  "communitycalendar.business.sponsor.monthly",
]);
const projectSupabaseURL = "https://fujngeynyosnplviyvbg.supabase.co";
// Apple's guidance: call the production App Store Server API first and, when the transaction is not found there
// (error 4040010 TransactionIdNotFoundError / HTTP 404), retry the sandbox API. App Review and TestFlight purchase
// with sandbox accounts against the production app, so both must verify. The environment Apple answered from is
// returned and stored; no single APPLE_ENVIRONMENT secret decides it any more.
type AppleEnvironment = "Production" | "Sandbox";
const appleHosts: Record<AppleEnvironment, string> = {
  Production: "https://api.storekit.itunes.apple.com",
  Sandbox: "https://api.storekit-sandbox.itunes.apple.com",
};
function allowedAppleEnvironments(): AppleEnvironment[] {
  const raw = (Deno.env.get("APPLE_ALLOWED_ENVIRONMENTS") ?? "Production,Sandbox").split(",").map((v) => v.trim());
  const list = raw.filter((v): v is AppleEnvironment => v === "Production" || v === "Sandbox");
  return list.length > 0 ? list : ["Production", "Sandbox"];
}
async function appleNotFoundInThisEnvironment(response: Response): Promise<boolean> {
  if (response.status !== 404) return false;
  try {
    const body = await response.clone().json();
    return body?.errorCode === undefined || body.errorCode === 4040010;
  } catch {
    return true;
  }
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    const config = readConfig();
    const authHeader = request.headers.get("Authorization") ?? "";
    if (!authHeader.startsWith("Bearer ")) {
      return jsonResponse({ error: "Authentication required" }, 401);
    }

    const body = await readSubscriptionRequest(request);
    const shapeError = validateRequestShape(body);
    if (shapeError) {
      return jsonResponse({ error: shapeError }, 400);
    }

    const userClient = createClient(config.supabaseUrl, config.supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userData, error: userError } = await userClient.auth.getUser();
    const authUser = userData.user as {
      id?: string;
      email_confirmed_at?: string | null;
      confirmed_at?: string | null;
    } | null;
    if (userError || !authUser?.id) {
      return jsonResponse({ error: "Authentication failed" }, 401);
    }
    if (!authUser.email_confirmed_at && !authUser.confirmed_at) {
      return jsonResponse({ error: "Email verification required before business subscriptions" }, 403);
    }

    const userID = authUser.id;
    const verified = await fetchAppleSignedTransaction(config, body.transaction_id);
    const appleEnvironment = verified.environment;
    const claims = decodeAppleTransactionClaims(verified.signedTransaction);
    const claimError = validateAppleClaims({
      request: body,
      claims,
      expectedBundleID: config.appleBundleID,
      expectedEnvironment: appleEnvironment,
      expectedUserID: userID,
    });
    if (claimError) {
      return jsonResponse({ status: "rejected", error: claimError }, 409);
    }

    const subscriptionState = await fetchVerifiedAppleSubscriptionState(
      config,
      claims,
      body.product_id,
      appleEnvironment,
    );
    const subscriptionStateError = validateAppleSubscriptionState({
      request: body,
      state: subscriptionState,
      expectedBundleID: config.appleBundleID,
      expectedEnvironment: appleEnvironment,
      expectedUserID: userID,
    });
    if (subscriptionStateError) {
      return jsonResponse({ status: "rejected", error: subscriptionStateError }, 409);
    }

    if (body.signed_transaction_jws) {
      const clientClaims = decodeAppleTransactionClaims(body.signed_transaction_jws);
      const clientEvidenceError = validateClientTransactionEvidence(clientClaims, claims);
      if (clientEvidenceError) {
        return jsonResponse({ status: "rejected", error: clientEvidenceError }, 409);
      }
    }

    const serviceClient = createClient(config.supabaseUrl, config.supabaseServiceRoleKey, {
      auth: { persistSession: false },
    });
    const { data, error } = await serviceClient.rpc("process_verified_apple_business_subscription", {
      p_business_profile_id: body.business_profile_id,
      p_owner_user_id: userID,
      p_product_id: subscriptionState.transaction.productId,
      p_apple_original_transaction_id: subscriptionState.transaction.originalTransactionId ??
        subscriptionState.transaction.transactionId,
      p_current_period_start: subscriptionState.currentPeriodStart,
      p_current_period_end: subscriptionState.accessEndsAt,
      p_subscription_status: subscriptionState.subscriptionStatus,
    });

    if (error) {
      console.error("Subscription processing failed", {
        code: error.code,
        message: error.message,
        details: error.details,
      });
      return jsonResponse({ status: "rejected", error: "Subscription processing failed" }, 500);
    }

    const result = Array.isArray(data) ? data[0] : data;
    if (result?.business_subscription_id) {
      await serviceClient.from("business_subscriptions")
        .update({ apple_environment: appleEnvironment })
        .eq("id", result.business_subscription_id);
    }
    return jsonResponse({
      status: result?.status ?? "rejected",
      business_subscription_id: result?.business_subscription_id ?? null,
      apple_status: subscriptionState.appleStatus,
      subscription_status: subscriptionState.subscriptionStatus,
      current_period_end: subscriptionState.accessEndsAt,
      product_id: subscriptionState.transaction.productId ?? null,
      message: result?.message ?? null,
    });
  } catch (error) {
    console.error("Business subscription verification failed", {
      message: error instanceof Error ? error.message : String(error),
    });
    return jsonResponse({
      status: "rejected",
      error: error instanceof Error ? error.message : "Unexpected subscription verification failure",
    }, 500);
  }
});

function readConfig() {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? projectSupabaseURL;
  const supabaseAnonKey = requiredSupabaseKey("SUPABASE_ANON_KEY", "SUPABASE_PUBLISHABLE_KEYS");
  const supabaseServiceRoleKey = requiredSupabaseKey("SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_SECRET_KEYS");
  const appleIssuerID = requiredEnv("APPLE_ISSUER_ID");
  const appleKeyID = requiredEnv("APPLE_KEY_ID");
  const applePrivateKey = requiredEnv("APPLE_PRIVATE_KEY");
  const appleBundleID = requiredEnv("APPLE_BUNDLE_ID");
  return {
    supabaseUrl,
    supabaseAnonKey,
    supabaseServiceRoleKey,
    appleIssuerID,
    appleKeyID,
    applePrivateKey,
    appleBundleID,
  };
}

async function readSubscriptionRequest(request: Request): Promise<SubscriptionRequest> {
  try {
    return await request.json();
  } catch {
    throw new Error("Invalid JSON request body");
  }
}

function validateRequestShape(body: SubscriptionRequest): string | null {
  if (!uuidPattern.test(body.business_profile_id ?? "")) {
    return "business_profile_id must be a UUID";
  }
  if (!body.transaction_id || body.transaction_id.trim().length === 0) {
    return "transaction_id is required";
  }
  if (!productAllowlist.has(body.product_id)) {
    return "product_id is not supported";
  }
  return null;
}

function validateAppleClaims(input: {
  request: SubscriptionRequest;
  claims: AppleTransactionClaims;
  expectedBundleID: string;
  expectedEnvironment: string;
  expectedUserID: string;
}): string | null {
  if (input.claims.transactionId !== input.request.transaction_id) {
    return "Apple transaction id mismatch";
  }
  if (input.claims.productId !== input.request.product_id) {
    return "Apple product id mismatch";
  }
  if (input.claims.bundleId !== input.expectedBundleID) {
    return "Apple bundle id mismatch";
  }
  if (input.claims.environment !== input.expectedEnvironment) {
    return "Apple environment mismatch";
  }
  if (input.claims.appAccountToken && input.claims.appAccountToken !== input.expectedUserID) {
    return "Apple app account token mismatch";
  }
  if (input.claims.revocationDate) {
    return "Apple subscription is revoked or refunded";
  }
  if (!input.claims.purchaseDate) {
    return "Apple purchase date missing";
  }
  return null;
}

function validateClientTransactionEvidence(
  clientClaims: AppleTransactionClaims,
  appleClaims: AppleTransactionClaims,
): string | null {
  const matchingFields: Array<[keyof AppleTransactionClaims, string]> = [
    ["transactionId", "transaction id"],
    ["originalTransactionId", "original transaction id"],
    ["bundleId", "bundle id"],
    ["productId", "product id"],
    ["appAccountToken", "app account token"],
    ["environment", "environment"],
  ];

  for (const [field, label] of matchingFields) {
    if ((clientClaims[field] ?? null) !== (appleClaims[field] ?? null)) {
      return `Client transaction ${label} does not match Apple's verified transaction`;
    }
  }

  return null;
}

function validateAppleSubscriptionState(input: {
  request: SubscriptionRequest;
  state: VerifiedAppleSubscriptionState;
  expectedBundleID: string;
  expectedEnvironment: string;
  expectedUserID: string;
}): string | null {
  const claims = input.state.transaction;
  if (!claims.productId || !productAllowlist.has(claims.productId)) {
    return "Apple subscription product id is not supported";
  }
  if (claims.bundleId !== input.expectedBundleID) {
    return "Apple subscription bundle id mismatch";
  }
  if (claims.environment !== input.expectedEnvironment) {
    return "Apple subscription environment mismatch";
  }
  if (claims.appAccountToken && claims.appAccountToken !== input.expectedUserID) {
    return "Apple subscription app account token mismatch";
  }
  if (claims.revocationDate) {
    return "Apple subscription is revoked or refunded";
  }
  return null;
}

async function fetchVerifiedAppleSubscriptionState(
  config: ReturnType<typeof readConfig>,
  seedClaims: AppleTransactionClaims,
  requestedProductId: string,
  environment: AppleEnvironment,
): Promise<VerifiedAppleSubscriptionState> {
  const originalID = seedClaims.originalTransactionId ?? seedClaims.transactionId;
  if (!originalID) {
    throw new Error("Apple original transaction id missing");
  }

  const response = await fetchAppleSubscriptionStatus(config, originalID, environment);
  if (response.bundleId !== config.appleBundleID) {
    throw new Error("Apple subscription status bundle id mismatch");
  }
  if (response.environment !== environment) {
    throw new Error("Apple subscription status environment mismatch");
  }

  const candidates: VerifiedAppleSubscriptionState[] = [];
  for (const group of response.data ?? []) {
    for (const item of group.lastTransactions ?? []) {
      if (!item.signedTransactionInfo) continue;
      const transaction = decodeAppleTransactionClaims(item.signedTransactionInfo);
      if (!transaction.productId || !productAllowlist.has(transaction.productId)) continue;
      const renewal = item.signedRenewalInfo
        ? decodeAppleRenewalClaims(item.signedRenewalInfo)
        : {};
      candidates.push(subscriptionStateFromStatusItem(item.status, transaction, renewal));
    }
  }

  if (candidates.length === 0) {
    throw new Error("Apple subscription status did not include a supported member subscription");
  }

  candidates.sort(compareSubscriptionState);

  const requestedMatch = candidates.find((c) =>
    c.transaction.productId === requestedProductId &&
    (c.subscriptionStatus === "active" || c.subscriptionStatus === "grace_period")
  );
  const sameOriginal = candidates.filter((c) =>
    (c.transaction.originalTransactionId ?? c.transaction.transactionId) === originalID
  );
  const best = requestedMatch ?? sameOriginal[0] ?? candidates[0];

  if (best.subscriptionStatus !== "active" && best.subscriptionStatus !== "grace_period") {
    throw new Error(
      `Apple subscription is ${best.subscriptionStatus}. Please renew or start a new sandbox purchase.`,
    );
  }
  if (!best.accessEndsAt || new Date(best.accessEndsAt) <= new Date()) {
    throw new Error(
      "Apple subscription has no current verified access period. Please renew or start a new sandbox purchase.",
    );
  }
  return best;
}

function subscriptionStateFromStatusItem(
  appleStatus: number | undefined,
  transaction: AppleTransactionClaims,
  renewal: AppleRenewalClaims,
): VerifiedAppleSubscriptionState {
  const subscriptionStatus = subscriptionStatusFromAppleStatus(appleStatus, transaction);
  const periodEnd = dateFromAppleMilliseconds(transaction.expiresDate)?.toISOString() ?? null;
  const graceEnd = dateFromAppleMilliseconds(renewal.gracePeriodExpiresDate)?.toISOString() ?? null;
  const accessEndsAt = subscriptionStatus === "grace_period"
    ? laterISODate(periodEnd, graceEnd)
    : periodEnd;

  return {
    appleStatus: appleStatus ?? 0,
    subscriptionStatus,
    transaction,
    renewal,
    currentPeriodStart: dateFromAppleMilliseconds(transaction.purchaseDate)?.toISOString() ?? null,
    currentPeriodEnd: periodEnd,
    accessEndsAt,
  };
}

function subscriptionStatusFromAppleStatus(
  appleStatus: number | undefined,
  transaction: AppleTransactionClaims,
): string {
  if (transaction.revocationDate || appleStatus === 5) return "revoked";
  if (appleStatus === 1) return "active";
  if (appleStatus === 3) return "past_due";
  if (appleStatus === 4) return "grace_period";
  if (appleStatus === 2) return "expired";
  return "expired";
}

function compareSubscriptionState(
  lhs: VerifiedAppleSubscriptionState,
  rhs: VerifiedAppleSubscriptionState,
): number {
  const rank = (state: VerifiedAppleSubscriptionState) => {
    switch (state.subscriptionStatus) {
      case "active":
        return 0;
      case "grace_period":
        return 1;
      case "past_due":
        return 2;
      case "expired":
        return 3;
      case "revoked":
        return 4;
      default:
        return 5;
    }
  };
  const rankDiff = rank(lhs) - rank(rhs);
  if (rankDiff !== 0) return rankDiff;
  return new Date(rhs.accessEndsAt ?? rhs.currentPeriodEnd ?? 0).getTime() -
    new Date(lhs.accessEndsAt ?? lhs.currentPeriodEnd ?? 0).getTime();
}

function laterISODate(lhs: string | null, rhs: string | null): string | null {
  if (!lhs) return rhs;
  if (!rhs) return lhs;
  return new Date(lhs) >= new Date(rhs) ? lhs : rhs;
}

async function fetchAppleSignedTransaction(
  config: ReturnType<typeof readConfig>,
  transactionID: string,
): Promise<{ signedTransaction: string; environment: AppleEnvironment }> {
  const token = await createAppStoreServerJWT(config);
  for (const environment of allowedAppleEnvironments()) {
    const response = await fetch(
      `${appleHosts[environment]}/inApps/v1/transactions/${encodeURIComponent(transactionID)}`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    if (await appleNotFoundInThisEnvironment(response)) continue;
    if (!response.ok) {
      console.error("Apple transaction verification failed", { status: response.status, environment });
      throw new Error(`Apple transaction verification failed (${response.status})`);
    }
    const payload = await response.json();
    if (!payload.signedTransactionInfo || typeof payload.signedTransactionInfo !== "string") {
      throw new Error("Apple transaction response missing signed transaction info");
    }
    return { signedTransaction: payload.signedTransactionInfo, environment };
  }
  throw new Error("Apple could not find this transaction in Production or Sandbox");
}

async function fetchAppleSubscriptionStatus(
  config: ReturnType<typeof readConfig>,
  transactionID: string,
  environment: AppleEnvironment,
): Promise<AppleSubscriptionStatusResponse> {
  const token = await createAppStoreServerJWT(config);
  const response = await fetch(
    `${appleHosts[environment]}/inApps/v1/subscriptions/${encodeURIComponent(transactionID)}`,
    { headers: { Authorization: `Bearer ${token}` } },
  );
  if (!response.ok) {
    console.error("Apple subscription status lookup failed", { status: response.status, environment });
    throw new Error(`Apple subscription status lookup failed (${response.status})`);
  }
  return await response.json();
}

async function createAppStoreServerJWT(config: ReturnType<typeof readConfig>): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "ES256", kid: config.appleKeyID, typ: "JWT" };
  const payload = {
    iss: config.appleIssuerID,
    iat: now,
    exp: now + 600,
    aud: "appstoreconnect-v1",
    bid: config.appleBundleID,
  };
  const signingInput = `${base64URLJSON(header)}.${base64URLJSON(payload)}`;
  const privateKey = await importPrivateKey(config.applePrivateKey);
  const signature = new Uint8Array(
    await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      privateKey,
      new TextEncoder().encode(signingInput),
    ),
  );
  return `${signingInput}.${base64URLBytes(normalizeEs256Signature(signature))}`;
}

async function importPrivateKey(pemValue: string): Promise<CryptoKey> {
  const pem = pemValue.replace(/\\n/g, "\n");
  const base64 = pem
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s/g, "");
  const binary = Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
  return await crypto.subtle.importKey(
    "pkcs8",
    binary,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
}

function decodeAppleTransactionClaims(signedTransaction: string): AppleTransactionClaims {
  const parts = signedTransaction.split(".");
  if (parts.length !== 3) {
    throw new Error("Apple signed transaction is not a JWS");
  }
  return JSON.parse(new TextDecoder().decode(base64URLDecode(parts[1])));
}

function decodeAppleRenewalClaims(signedRenewalInfo: string): AppleRenewalClaims {
  const parts = signedRenewalInfo.split(".");
  if (parts.length !== 3) {
    throw new Error("Apple signed renewal info is not a JWS");
  }
  return JSON.parse(new TextDecoder().decode(base64URLDecode(parts[1])));
}

function dateFromAppleMilliseconds(value: number | undefined): Date | null {
  return value ? new Date(value) : null;
}

function normalizeEs256Signature(signature: Uint8Array): Uint8Array {
  if (signature.length === 64) {
    return signature;
  }
  if (signature[0] !== 0x30) {
    throw new Error("Unexpected ES256 signature format");
  }

  let offset = 2;
  if (signature[offset] !== 0x02) {
    throw new Error("Unexpected ES256 R component");
  }
  const rLength = signature[offset + 1];
  const r = signature.slice(offset + 2, offset + 2 + rLength);
  offset = offset + 2 + rLength;

  if (signature[offset] !== 0x02) {
    throw new Error("Unexpected ES256 S component");
  }
  const sLength = signature[offset + 1];
  const s = signature.slice(offset + 2, offset + 2 + sLength);

  const normalized = new Uint8Array(64);
  normalized.set(trimOrPadInteger(r), 0);
  normalized.set(trimOrPadInteger(s), 32);
  return normalized;
}

function trimOrPadInteger(value: Uint8Array): Uint8Array {
  const trimmed = value.length > 32 ? value.slice(value.length - 32) : value;
  const output = new Uint8Array(32);
  output.set(trimmed, 32 - trimmed.length);
  return output;
}

function base64URLJSON(value: unknown): string {
  return base64URLBytes(new TextEncoder().encode(JSON.stringify(value)));
}

function base64URLBytes(value: Uint8Array): string {
  let binary = "";
  value.forEach((byte) => {
    binary += String.fromCharCode(byte);
  });
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function base64URLDecode(value: string): Uint8Array {
  const base64 = value.replace(/-/g, "+").replace(/_/g, "/");
  const padded = base64.padEnd(base64.length + ((4 - base64.length % 4) % 4), "=");
  return Uint8Array.from(atob(padded), (character) => character.charCodeAt(0));
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name);
  if (!value) {
    throw new Error(`${name} is not configured`);
  }
  return value;
}

function requiredSupabaseKey(legacyName: string, defaultDictionaryName: string): string {
  const legacyValue = Deno.env.get(legacyName);
  if (legacyValue) {
    return legacyValue;
  }
  const dictionaryValue = Deno.env.get(defaultDictionaryName);
  if (!dictionaryValue) {
    throw new Error(`${defaultDictionaryName} is not configured`);
  }
  const parsed = JSON.parse(dictionaryValue);
  const firstKey = firstStringValue(parsed);
  if (!firstKey) {
    throw new Error(`${defaultDictionaryName} does not contain a usable key`);
  }
  return firstKey;
}

function firstStringValue(value: unknown): string | null {
  if (typeof value === "string" && value.trim().length > 0) {
    return value;
  }
  if (Array.isArray(value)) {
    for (const item of value) {
      const match = firstStringValue(item);
      if (match) return match;
    }
  }
  if (value && typeof value === "object") {
    for (const item of Object.values(value)) {
      const match = firstStringValue(item);
      if (match) return match;
    }
  }
  return null;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}