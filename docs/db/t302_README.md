# t302 – push notifications switched on (20 Nov 2026)

Applied live (project fujngeynyosnplviyvbg), in this order:
1. `t302_01_push_dispatch_vault_secret.sql` – random 32-byte secret created *inside* Vault
   (`push_dispatch_secret`, never printed) + `public.push_dispatch_secret_matches(text)`
   (security definer, service_role only).
2. Edge function `send-push-notifications` v11 -> **v12** (verify_jwt false). Caller must send
   header `x-push-dispatch-secret`; checked against env `PUSH_DISPATCH_SECRET` if set, else Vault via RPC.
   Reports missing APNs settings by name. Bad/no secret -> 403 (verified).
3. `t295_01_push_dispatch_schedule.sql` (begin/commit stripped) – pg_net + pg_cron, job
   `send-push-notifications` every minute, only calls out when a notification is queued.

Verified: first run 15:23 NZDT, HTTP 200, queued notification processed -> `skipped`
("No active iOS push token for this user" – 0 devices registered). apns_configured true.

Rollback (in order):
1. `select cron.unschedule('send-push-notifications');`
2. Redeploy v11 source (git: this file's parent commit of supabase/functions/send-push-notifications/index.ts).
3. `supabase/rollbacks/t302_01_push_dispatch_vault_secret_rollback.sql`
