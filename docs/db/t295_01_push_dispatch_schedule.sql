-- PREPARED ONLY (t295). NOT applied to live. Needs Isaac's OK before anyone runs it.
-- Project: fujngeynyosnplviyvbg. Run in the Supabase SQL editor as one script; it is wrapped in a transaction.
-- Audit M1: nothing ever calls the send-push-notifications edge function, so queued pushes never go out.
-- This adds a once-a-minute schedule that calls it ONLY when something is queued.
--
-- BEFORE running (done by Isaac/parent, never pasted into chat or git):
--   1. Make a new random secret (e.g. 40+ random characters).
--   2. Supabase dashboard > Edge Functions > Secrets: set PUSH_DISPATCH_SECRET to that value.
--   3. Supabase dashboard > Project Settings > Vault: add a secret named push_dispatch_secret with the SAME value.
--      (or: select vault.create_secret('<value>', 'push_dispatch_secret');  -- run in the editor, not saved anywhere)
-- Note: one notification has been queued since 16 Oct 2026; once this runs it is processed (no devices are
-- registered yet, so it will be marked "skipped", not sent).

begin;

create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron;

select cron.schedule(
  'send-push-notifications',
  '* * * * *',
  $job$
    select net.http_post(
      url := 'https://fujngeynyosnplviyvbg.supabase.co/functions/v1/send-push-notifications',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-push-dispatch-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'push_dispatch_secret' limit 1)
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 20000
    )
    where exists (select 1 from public.user_notifications where push_status = 'queued');
  $job$
);

commit;

-- Verify afterwards:
--   select jobname, schedule, active from cron.job where jobname = 'send-push-notifications';
--   select status, return_message, start_time from cron.job_run_details order by start_time desc limit 5;
--   select push_status, count(*) from public.user_notifications group by 1;
