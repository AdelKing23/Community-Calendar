-- Build 24 (App Review Guideline 1.2): account copy of a person's blocked hosts.
-- STATUS: FILE ONLY. NOT APPLIED to any live database. Needs Isaac's exact yes before it is run on
-- Coast Calendar Supabase (fujngeynyosnplviyvbg).
-- The iOS app (build 24) syncs to this table when signed in. Until it exists, the app gets a 404/PGRST205 and
-- quietly stays device-only, so applying it before or after build 24 is live are both safe.
-- Tested on a throwaway local Postgres on the box only (see coast-calendar-review/SOURCES_LOG.md).
-- Rollback: supabase/rollbacks/20261203120000_b24_user_blocked_hosts_rollback.sql

begin;

create table if not exists public.user_blocked_hosts (
    user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    blocked_id uuid not null,               -- business_profiles.id, or an author's user id
    blocked_kind text not null check (blocked_kind in ('organisation', 'person')),
    display_name text check (display_name is null or char_length(display_name) <= 200),
    created_at timestamptz not null default now(),
    primary key (user_id, blocked_id)
);

comment on table public.user_blocked_hosts is
    'Build 24 / Guideline 1.2: hosts or people a user has blocked. Each user sees and changes only their own rows.';

create index if not exists user_blocked_hosts_blocked_id_idx on public.user_blocked_hosts (blocked_id);

alter table public.user_blocked_hosts enable row level security;

drop policy if exists "user_blocked_hosts_select_own" on public.user_blocked_hosts;
create policy "user_blocked_hosts_select_own" on public.user_blocked_hosts
    for select to authenticated
    using (user_id = (select auth.uid()));

drop policy if exists "user_blocked_hosts_insert_own" on public.user_blocked_hosts;
create policy "user_blocked_hosts_insert_own" on public.user_blocked_hosts
    for insert to authenticated
    with check (user_id = (select auth.uid()));

drop policy if exists "user_blocked_hosts_delete_own" on public.user_blocked_hosts;
create policy "user_blocked_hosts_delete_own" on public.user_blocked_hosts
    for delete to authenticated
    using (user_id = (select auth.uid()));

-- No update policy: the app only inserts (ON CONFLICT DO NOTHING) and deletes.

revoke all on public.user_blocked_hosts from anon;
revoke all on public.user_blocked_hosts from authenticated;
grant select, insert, delete on public.user_blocked_hosts to authenticated;

-- Account deletion: rows go with auth.users (on delete cascade).

commit;
