-- Rollback for t295_01: stop the push schedule. Extensions are left installed (harmless); drop them only if wanted.
select cron.unschedule('send-push-notifications');
-- optional: drop extension if exists pg_cron; drop extension if exists pg_net;
