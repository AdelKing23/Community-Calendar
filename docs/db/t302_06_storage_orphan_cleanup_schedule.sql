-- t302_06: PREPARED ONLY, NOT APPLIED. Needs Isaac's go-ahead because it needs an edge-function deploy.
-- Steps (in order):
--   1. Deploy edge function `storage-orphan-cleanup` (supabase/functions/storage-orphan-cleanup/index.ts), verify_jwt off
--      (it checks the Vault dispatch secret itself).
--   2. Call it once in dry-run mode and read public.storage_cleanup_log.
--   3. Apply this file: daily at 03:30 NZ time (14:30 UTC) it runs in delete mode, max 100 photos per run.
-- Rollback: supabase/rollbacks/t302_05_storage_orphan_cleanup_rollback.sql (unschedules this job first).
select cron.schedule(
  'storage-orphan-cleanup',
  '30 14 * * *',
  $job$
    select net.http_post(
      url := 'https://fujngeynyosnplviyvbg.supabase.co/functions/v1/storage-orphan-cleanup',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-push-dispatch-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'push_dispatch_secret' limit 1)
      ),
      body := '{"mode":"delete"}'::jsonb,
      timeout_milliseconds := 60000
    );
  $job$
);
