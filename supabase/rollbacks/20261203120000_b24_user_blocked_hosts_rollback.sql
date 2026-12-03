-- Rollback for 20261203120000_b24_user_blocked_hosts.sql (FILE ONLY, not applied anywhere).
begin;
drop table if exists public.user_blocked_hosts;
commit;
