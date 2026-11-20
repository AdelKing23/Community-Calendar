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

# t302 – edits to live content and org public details wait for Support (20 Nov 2026)

Snapshot taken first: `~/Projects/CoastCalendar-backups/t302/t302_before_snapshot.json`
(functions, triggers, policies, row counts; md5 86a05049af02e91740ba1e231d189d90).

Applied live, in this order:
4. `t302_02_listing_edit_review_photo_notify.sql`
   - storage policy: owner can upload to `listing-images/<uid>/<event_id>/pending-edits/…` (private, unreferenced).
   - `ab_validate_event_change_request` trigger: checks `new_image.storage_path` (own pending-edits path, object exists), strips unknown keys.
   - `support_apply_event_change_request` now also swaps in the new cover photo; phone only changes if sent.
   - `zz_notify_owner_on_change_request_decision`: owner notified on approve / reject (with Support note).
   - `ac_guard_published_notice_content`: owners can't silently change a published notice's content.
5. `t302_03_org_public_details_review.sql`
   - table `org_profile_revisions` (RLS: owner + Support read, no direct writes; one pending per org).
   - `zy_hold_org_public_changes` on `business_profiles` + `public_member_profiles`: owner edits to public
     fields of a live org are held (old values stay live) and saved as a pending revision; Support alerted.
   - replaces t295_04 "goes live and alerts Support" triggers (function kept).
   - RPCs `support_review_org_profile_revision(id, approve, note)` and `owner_withdraw_org_profile_revision(id)`.

Verified with `t302_verify_02_03_live_always_rolls_back.sql` (always ends in an exception, nothing kept).

Rollback (reverse order):
1. `supabase/rollbacks/t302_03_org_public_details_review_rollback.sql` (pending org revisions are lost)
2. `supabase/rollbacks/t302_02_listing_edit_review_photo_notify_rollback.sql`

# t302_04 – 16 Oct data copy deleted (20 Nov 2026, 4:40 pm NZDT)
Export by Isaac (pg_dump, 4:37 pm) verified: 29 tables, every row count matched live; then
`drop schema backup_20261016 cascade` (`t302_04_drop_backup_20261016.sql`). Confirmed gone.
Restore: `supabase/rollbacks/t302_04_drop_backup_20261016_rollback.md` (psql from the export file).

# t302_05/06 – clean-up of photos left unused after edits (20 Nov 2026)
Applied live: `t302_05_storage_orphan_cleanup.sql` – log table `storage_cleanup_log` (Support-read only) and
service-role-only, read-only functions `storage_orphan_candidates(grace)` / `storage_cleanup_dry_run(grace)` /
`storage_cleanup_record(...)`. Grace is never below 7 days. Only edit-related photos qualify, and any mention of the
path in any public table keeps it (history-only columns excepted). Removes nothing by itself.
Dry run (live): 0 photos eligible (only 2 files exist; both in use). Rule test: `t302_verify_05_cleanup_always_rolls_back.sql`.
NOT applied (needs an edge deploy go-ahead): `supabase/functions/storage-orphan-cleanup` + `t302_06_..._schedule.sql`
(daily 03:30 NZ, delete mode, max 100/run, re-checks each photo, logs every outcome).
Rollback: `supabase/rollbacks/t302_05_storage_orphan_cleanup_rollback.sql`.
