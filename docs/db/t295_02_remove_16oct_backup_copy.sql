-- PREPARED ONLY (t295). NOT applied to live. Needs Isaac's OK before anyone runs it.
-- Project: fujngeynyosnplviyvbg. Run in the Supabase SQL editor as one script; it is wrapped in a transaction.
-- Audit M2: schema backup_20261016 is a full copy (29 tables) of the live data from 16 Oct 2026, including logins
-- (auth_users, auth_identities), push tokens and support messages. Accounts deleted since then still exist in it.
-- It is not reachable through the app or API (no grants), so the risk is keeping personal data we promised to delete.
--
-- OPTIONAL first step (only if Isaac wants an offline copy): export it to an encrypted file kept off the server, e.g.
--   pg_dump "<connection string>" --schema=backup_20261016 --no-owner | gzip | openssl enc -aes-256-cbc -pbkdf2 -out backup_20261016.sql.gz.enc
-- That export would still contain deleted people's data, so the recommended choice is NOT to keep one.

begin;
-- Safety check: refuse to run if anything outside the backup schema depends on it.
do $$
begin
  if exists (
    select 1 from pg_depend d
    join pg_class c on c.oid = d.objid
    join pg_namespace n on n.oid = c.relnamespace
    where d.refobjid in (select oid from pg_class where relnamespace = 'backup_20261016'::regnamespace)
      and n.nspname <> 'backup_20261016'
  ) then
    raise exception 'Something outside backup_20261016 depends on it; stop and check.';
  end if;
end $$;

drop schema backup_20261016 cascade;
commit;

-- Verify: select count(*) from pg_namespace where nspname = 'backup_20261016';  -- expect 0
