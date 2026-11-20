import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

type UserNotification = {
  id: string;
  user_id: string;
  title: string;
  body: string;
  notification_type: string;
  related_table: string | null;
  related_id: string | null;
  push_attempts: number;
};

type PushToken = {
  id: string;
  user_id: string;
  token: string;
  environment: "development" | "production";
  bundle_id: string;
};

const projectSupabaseURL = "https://fujngeynyosnplviyvbg.supabase.co";

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    const config = readConfig();
    const providedSecret = request.headers.get("x-push-dispatch-secret") ?? "";
    const supabase = createClient(config.supabaseURL, config.serviceRoleKey, {
      auth: { persistSession: false },
    });

    // t302: the dispatch secret lives in Supabase Vault ("push_dispatch_secret"); the database compares it, so the
    // secret itself is never read into this function. A PUSH_DISPATCH_SECRET env value, if set, is also accepted.
    let authorised = config.dispatchSecret !== "" && providedSecret === config.dispatchSecret;
    if (!authorised && providedSecret !== "") {
      const { data: matches } = await supabase.rpc("push_dispatch_secret_matches", { p_secret: providedSecret });
      authorised = matches === true;
    }
    if (!authorised) {
      return jsonResponse({ error: "Forbidden" }, 403);
    }

    const { data: notifications, error } = await supabase
      .from("user_notifications")
      .select("id,user_id,title,body,notification_type,related_table,related_id,push_attempts")
      .eq("push_status", "queued")
      .order("created_at", { ascending: true })
      .limit(25);

    if (error) {
      throw new Error("Could not load queued notifications");
    }

    const results = [];
    for (const notification of (notifications ?? []) as UserNotification[]) {
      results.push(await sendNotification(supabase, config, notification));
    }

    return jsonResponse({
      status: "ok",
      processed: results.length,
      results,
      apns_configured: config.missingAPNs.length === 0,
      apns_missing: config.missingAPNs,
    });
  } catch (error) {
    return jsonResponse({
      status: "failed",
      error: error instanceof Error ? error.message : "Unexpected push dispatch failure",
    }, 500);
  }
});

async function sendNotification(
  // deno-lint-ignore no-explicit-any
  supabase: SupabaseClient<any, any, any>,
  config: ReturnType<typeof readConfig>,
  notification: UserNotification,
) {
  // Claim the row atomically so two overlapping dispatch runs can never send the same notification twice.
  const { data: claimed } = await supabase
    .from("user_notifications")
    .update({
      push_status: "sending",
      push_attempts: notification.push_attempts + 1,
      push_last_attempt_at: new Date().toISOString(),
      push_error: null,
    })
    .eq("id", notification.id)
    .eq("push_status", "queued")
    .select("id");
  if (!claimed || claimed.length === 0) {
    return { id: notification.id, status: "skipped", reason: "already_claimed" };
  }

  // Strictly per-user: only this recipient's own active device tokens (a token belongs to one account, enforced
  // by the unique index + push_token_single_owner trigger), re-checked here in case of any data drift.
  const { data: tokens, error: tokenError } = await supabase
    .from("user_push_tokens")
    .select("id,user_id,token,environment,bundle_id")
    .eq("user_id", notification.user_id)
    .is("disabled_at", null);

  if (tokenError) {
    await markNotification(supabase, notification.id, "failed", "Could not load push tokens");
    return { id: notification.id, status: "failed", error: "token_load_failed" };
  }

  const activeTokens = ((tokens ?? []) as PushToken[]).filter((token) => token.user_id === notification.user_id);
  if (activeTokens.length === 0) {
    await markNotification(supabase, notification.id, "skipped", "No active iOS push token for this user");
    return { id: notification.id, status: "skipped", reason: "no_tokens" };
  }

  // App icon badge = this recipient's real unread count (their own rows only), never a fixed number.
  const { count: unreadCount } = await supabase
    .from("user_notifications")
    .select("id", { count: "exact", head: true })
    .eq("user_id", notification.user_id)
    .is("read_at", null);
  const badge = Math.max(1, unreadCount ?? 1);

  if (config.missingAPNs.length > 0) {
    const reason = `APNs not configured (missing: ${config.missingAPNs.join(", ")})`;
    await markNotification(supabase, notification.id, "failed", reason);
    return { id: notification.id, status: "failed", error: reason };
  }

  const jwt = await createAPNsJWT(config);
  const outcomes = [];
  for (const token of activeTokens) {
    const outcome = await sendAPNsPush(config, jwt, notification, token, badge);
    outcomes.push(outcome);

    if (outcome.shouldDisableToken) {
      await supabase
        .from("user_push_tokens")
        .update({ disabled_at: new Date().toISOString(), updated_at: new Date().toISOString() })
        .eq("id", token.id);
    }
  }

  const sentCount = outcomes.filter((outcome) => outcome.status === "sent").length;
  if (sentCount > 0) {
    await supabase
      .from("user_notifications")
      .update({
        push_status: "sent",
        push_sent_at: new Date().toISOString(),
        push_error: null,
      })
      .eq("id", notification.id);
    return { id: notification.id, status: "sent", sentCount, tokenCount: activeTokens.length };
  }

  const errorText = outcomes.map((outcome) => outcome.reason).filter(Boolean).join("; ") || "APNs delivery failed";
  await markNotification(supabase, notification.id, "failed", errorText);
  return { id: notification.id, status: "failed", error: errorText };
}

async function sendAPNsPush(
  config: ReturnType<typeof readConfig>,
  jwt: string,
  notification: UserNotification,
  token: PushToken,
  badge: number,
) {
  const host = token.environment === "production" ? "https://api.push.apple.com" : "https://api.sandbox.push.apple.com";
  const topic = token.bundle_id || config.bundleID;
  const payload = {
    aps: {
      alert: {
        title: notification.title,
        body: notification.body,
      },
      sound: "default",
      badge,
    },
    notification_id: notification.id,
    notification_type: notification.notification_type,
    related_table: notification.related_table,
    related_id: notification.related_id,
  };

  const response = await fetch(`${host}/3/device/${token.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": topic,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });

  if (response.ok) {
    return { tokenID: token.id, status: "sent" };
  }

  const failure = await readAPNsFailure(response);
  return {
    tokenID: token.id,
    status: "failed",
    reason: `${response.status}: ${failure}`,
    shouldDisableToken: response.status === 410 || failure === "BadDeviceToken" || failure === "Unregistered",
  };
}

async function markNotification(
  // deno-lint-ignore no-explicit-any
  supabase: SupabaseClient<any, any, any>,
  id: string,
  status: "failed" | "skipped",
  error: string,
) {
  await supabase
    .from("user_notifications")
    .update({
      push_status: status,
      push_error: error,
      push_last_attempt_at: new Date().toISOString(),
    })
    .eq("id", id);
}

function readConfig() {
  const supabaseURL = Deno.env.get("SUPABASE_URL") ?? projectSupabaseURL;
  const serviceRoleKey = requiredSupabaseKey("SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_SECRET_KEYS");
  const dispatchSecret = Deno.env.get("PUSH_DISPATCH_SECRET") ?? "";
  const apnsNames = ["APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY", "APNS_BUNDLE_ID"];
  const missingAPNs = apnsNames.filter((name) => !Deno.env.get(name));
  const teamID = Deno.env.get("APNS_TEAM_ID") ?? "";
  const keyID = Deno.env.get("APNS_KEY_ID") ?? "";
  const privateKey = Deno.env.get("APNS_PRIVATE_KEY") ?? "";
  const bundleID = Deno.env.get("APNS_BUNDLE_ID") ?? "";
  return { supabaseURL, serviceRoleKey, dispatchSecret, teamID, keyID, privateKey, bundleID, missingAPNs };
}

async function createAPNsJWT(config: ReturnType<typeof readConfig>): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "ES256", kid: config.keyID };
  const payload = { iss: config.teamID, iat: now };
  const signingInput = `${base64URLJSON(header)}.${base64URLJSON(payload)}`;
  const privateKey = await importPrivateKey(config.privateKey);
  const signature = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, privateKey, new TextEncoder().encode(signingInput)));
  return `${signingInput}.${base64URLBytes(normalizeEs256Signature(signature))}`;
}

async function importPrivateKey(pemValue: string): Promise<CryptoKey> {
  const pem = pemValue.replace(/\\n/g, "\n");
  const base64 = pem
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s/g, "");
  const binary = Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
  return await crypto.subtle.importKey("pkcs8", binary, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
}

function normalizeEs256Signature(signature: Uint8Array): Uint8Array {
  if (signature.length === 64) {
    return signature;
  }

  const sequence = Array.from(signature);
  if (sequence[0] !== 0x30) {
    return signature;
  }

  let offset = 2;
  if (sequence[offset] !== 0x02) {
    return signature;
  }
  const rLength = sequence[offset + 1];
  const r = sequence.slice(offset + 2, offset + 2 + rLength);
  offset = offset + 2 + rLength;
  if (sequence[offset] !== 0x02) {
    return signature;
  }
  const sLength = sequence[offset + 1];
  const s = sequence.slice(offset + 2, offset + 2 + sLength);
  return new Uint8Array([...leftPadTo32(r), ...leftPadTo32(s)]);
}

function leftPadTo32(bytes: number[]) {
  const normalized = bytes[0] === 0 ? bytes.slice(1) : bytes;
  return [...Array(Math.max(0, 32 - normalized.length)).fill(0), ...normalized].slice(-32);
}

async function readAPNsFailure(response: Response): Promise<string> {
  try {
    const body = await response.json();
    return typeof body.reason === "string" ? body.reason : response.statusText;
  } catch {
    return response.statusText;
  }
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

function base64URLJSON(value: unknown): string {
  return base64URLBytes(new TextEncoder().encode(JSON.stringify(value)));
}

function base64URLBytes(value: Uint8Array): string {
  let binary = "";
  value.forEach((byte) => {
    binary += String.fromCharCode(byte);
  });
  return btoa(binary)
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replaceAll("=", "");
}

function jsonResponse(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
