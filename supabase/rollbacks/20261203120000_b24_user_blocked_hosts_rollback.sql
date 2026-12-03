-- Rollback for 20261203120000_b24_user_blocked_hosts.sql (FILE ONLY, not applied anywhere).
-- Safe with build 24 installed: the app falls back to device-only blocking when the table is gone.
begin;
drop table if exists public.user_blocked_hosts;
commit;
