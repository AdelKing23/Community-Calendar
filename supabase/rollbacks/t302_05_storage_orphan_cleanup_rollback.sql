-- Rollback t302_05 (and t302_06 if applied). Removes nothing from storage; drops the clean-up helpers and log.
begin;
do $$ begin
  if exists (select 1 from cron.job where jobname = 'storage-orphan-cleanup') then
    perform cron.unschedule('storage-orphan-cleanup');
  end if;
end $$;
drop function if exists public.storage_cleanup_record(uuid, text, text, text, text);
drop function if exists public.storage_cleanup_dry_run(interval);
drop function if exists public.storage_orphan_candidates(interval);
drop table if exists public.storage_cleanup_log;
commit;
-- Edge function: delete `storage-orphan-cleanup` in the dashboard (or `supabase functions delete storage-orphan-cleanup`).
-- Photos already removed by a delete run cannot be restored from here; the log lists them.
