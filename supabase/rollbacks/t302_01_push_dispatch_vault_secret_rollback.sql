-- Rollback for t302_01 (run t302_02 rollback first to stop the schedule).
drop function if exists public.push_dispatch_secret_matches(text);
delete from vault.secrets where name = 'push_dispatch_secret';
