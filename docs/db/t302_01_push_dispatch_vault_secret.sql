-- t302_01 (Isaac approved push at 12:54 and again at t302): push dispatch secret lives in Supabase Vault.
-- The secret is generated inside the database and never printed, logged or stored anywhere else.
-- The send-push-notifications function (v12+) asks the database whether the caller's secret matches; it never reads it.

create extension if not exists pgcrypto with schema extensions;

do $$
begin
  if not exists (select 1 from vault.secrets where name = 'push_dispatch_secret') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'push_dispatch_secret',
      'Shared secret between the push cron job and the send-push-notifications edge function (t302).');
  end if;
end $$;

create or replace function public.push_dispatch_secret_matches(p_secret text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(p_secret, '') <> ''
     and exists (select 1 from vault.decrypted_secrets s where s.name = 'push_dispatch_secret' and s.decrypted_secret = p_secret);
$$;

revoke all on function public.push_dispatch_secret_matches(text) from public, anon, authenticated;
grant execute on function public.push_dispatch_secret_matches(text) to service_role;
