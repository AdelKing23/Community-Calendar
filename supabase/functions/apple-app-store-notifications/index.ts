import { createClient } from "npm:@supabase/supabase-js@2";

type AppleNotificationPayload = {
  notificationType?: string;
  subtype?: string;
  notificationUUID?: string;
  data?: {
    bundleId?: string;
    environment?: string;
    signedTransactionInfo?: string;
  };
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

const productAllowlist = new Set([
  "communitycalendar.business.local.monthly",
  "communitycalendar.business.growth.monthly",
  "communitycalendar.business.sponsor.monthly",
]);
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

const projectSupabaseURL = "https://fujngeynyosnplviyvbg.supabase.co";

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    const { signedPayload } = await request.json() as { signedPayload?: string };
    if (!signedPayload || typeof signedPayload !== "string") {
      return jsonResponse({ error: "signedPayload is required" }, 400);
    }

    const config = readConfig();
    const notification = decodeJWS<AppleNotificationPayload>(signedPayload);
    const signedTransaction = notification.data?.signedTransactionInfo;
    if (!signedTransaction) {
      return jsonResponse({ status: "ignored", message: "Notification did not include transaction info" });
    }

    const notificationClaims = decodeJWS<AppleTransactionClaims>(signedTransaction);
    const transactionID = notificationClaims.transactionId;
    if (!transactionID) {
      return jsonResponse({ status: "rejected", error: "Apple transaction id missing" }, 409);
    }

    // The notification body is unverified input: it only says which transaction to look up. Apple's own API answer
    // (Production first, then Sandbox) is the source of truth for status, product and environment.
    const verified = await fetchAppleSignedTransaction(config, transactionID);
    const claims = decodeJWS<AppleTransactionClaims>(verified.signedTransaction);
    const claimError = validateAppleClaims({
      notification,
      notificationClaims,
      claims,
      expectedBundleID: config.appleBundleID,
      expectedEnvironment: verified.environment,
    });
    if (claimError) {
      return jsonResponse({ status: "rejected", error: claimError }, 409);
    }

    const serviceClient = createClient(config.supabaseUrl, config.supabaseServiceRoleKey, {
      auth: { persistSession: false },
    });
    const subscriptionStatus = statusForVerifiedTransaction(claims);
    const { data, error } = await serviceClient.rpc("sync_apple_business_subscription_status", {
      p_apple_original_transaction_id: claims.originalTransactionId ?? claims.transactionId,
      p_product_id: claims.productId,
      p_status: subscriptionStatus,
      p_current_period_start: dateFromAppleMilliseconds(claims.purchaseDate)?.toISOString(),
      p_current_period_end: dateFromAppleMilliseconds(claims.expiresDate)?.toISOString() ?? null,
      p_notification_type: notification.notificationType ?? null,
      p_notification_subtype: notification.subtype ?? null,
    });

    if (error) {
      return jsonResponse({ status: "rejected", error: "Subscription lifecycle update failed" }, 500);
    }

    const result = Array.isArray(data) ? data[0] : data;
    return jsonResponse({
      status: result?.status ?? "updated",
      business_subscription_id: result?.business_subscription_id ?? null,
      message: result?.message ?? null,
      notification_uuid: notification.notificationUUID ?? null,
    });
  } catch (error) {
    return jsonResponse({
      status: "rejected",
      error: error instanceof Error ? error.message : "Unexpected Apple notification failure",
    }, 500);
  }
});

function readConfig() {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? projectSupabaseURL;
  const supabaseServiceRoleKey = requiredSupabaseKey("SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_SECRET_KEYS");
  const appleIssuerID = requiredEnv("APPLE_ISSUER_ID");
  const appleKeyID = requiredEnv("APPLE_KEY_ID");
  const applePrivateKey = requiredEnv("APPLE_PRIVATE_KEY");
  const appleBundleID = requiredEnv("APPLE_BUNDLE_ID");
  return { supabaseUrl, supabaseServiceRoleKey, appleIssuerID, appleKeyID, applePrivateKey, appleBundleID };
}

function validateAppleClaims(input: {
  notification: AppleNotificationPayload;
  notificationClaims: AppleTransactionClaims;
  claims: AppleTransactionClaims;
  expectedBundleID: string;
  expectedEnvironment: string;
}): string | null {
  if (input.claims.transactionId !== input.notificationClaims.transactionId) {
    return "Apple transaction id mismatch";
  }
  if (input.claims.originalTransactionId !== input.notificationClaims.originalTransactionId) {
    return "Apple original transaction id mismatch";
  }
  if (input.claims.productId !== input.notificationClaims.productId) {
    return "Apple product id mismatch";
  }
  if (!input.claims.productId || !productAllowlist.has(input.claims.productId)) {
    return "Apple product id is not supported";
  }
  if (input.claims.bundleId !== input.expectedBundleID || input.notification.data?.bundleId !== input.expectedBundleID) {
    return "Apple bundle id mismatch";
  }
  if (input.claims.environment !== input.expectedEnvironment || input.notification.data?.environment !== input.expectedEnvironment) {
    return "Apple environment mismatch";
  }
  return null;
}

function statusForVerifiedTransaction(claims: AppleTransactionClaims): string {
  if (claims.revocationDate) {
    return "revoked";
  }

  if (claims.expiresDate && Date.now() > claims.expiresDate) {
    return "expired";
  }

  return "active";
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

async function createAppStoreServerJWT(config: ReturnType<typeof readConfig>): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "ES256", kid: config.appleKeyID, typ: "JWT" };
  const payload = { iss: config.appleIssuerID, iat: now, exp: now + 600, aud: "appstoreconnect-v1", bid: config.appleBundleID };
  const signingInput = `${base64URLJSON(header)}.${base64URLJSON(payload)}`;
  const privateKey = await importPrivateKey(config.applePrivateKey);
  const signature = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, privateKey, new TextEncoder().encode(signingInput)));
  return `${signingInput}.${base64URLBytes(normalizeEs256Signature(signature))}`;
}

async function importPrivateKey(pemValue: string): Promise<CryptoKey> {
  const pem = pemValue.replace(/\\n/g, "\n");
  const base64 = pem.replace("-----BEGIN PRIVATE KEY-----", "").replace("-----END PRIVATE KEY-----", "").replace(/\s/g, "");
  const binary = Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
  return await crypto.subtle.importKey("pkcs8", binary, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
}

function decodeJWS<T>(signedValue: string): T {
  const parts = signedValue.split(".");
  if (parts.length !== 3) {
    throw new Error("Signed Apple payload is not a JWS");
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

function requiredSupabaseKey(primaryName: string, fallbackName: string): string {
  return Deno.env.get(primaryName) ?? requiredEnv(fallbackName);
}

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
