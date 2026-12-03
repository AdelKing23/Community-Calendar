-- Build 24 (App Review Guideline 1.2): optional server copy of a person's blocked hosts.
-- STATUS: FILE ONLY. NOT APPLIED to any database. Needs Isaac's exact yes before it is run on
-- Coast Calendar Supabase (fujngeynyosnplviyvbg). The iOS app works without it: build 24 keeps the
-- block list on the device and has BlockedContentStore.serverSyncEnabled = false.
-- Rollback: supabase/rollbacks/20261203120000_b24_user_blocked_hosts_rollback.sql

begin;

create table if not exists public.user_blocked_hosts (
    user_id uuid not null references auth.users(id) on delete cascade,
    blocked_id uuid not null,               -- business_profiles.id, or an author's user id
    blocked_kind text not null check (blocked_kind in ('organisation', 'person')),
    display_name text,
    created_at timestamptz not null default now(),
    primary key (user_id, blocked_id)
);

comment on table public.user_blocked_hosts is
    'Build 24 / Guideline 1.2: hosts or people a user has blocked. Private to that user; Support can read for abuse review.';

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

-- Support can see block counts per host to spot abuse (uses the existing helper).
drop policy if exists "user_blocked_hosts_select_support" on public.user_blocked_hosts;
create policy "user_blocked_hosts_select_support" on public.user_blocked_hosts
    for select to authenticated
    using (public.current_user_is_support());

revoke all on public.user_blocked_hosts from anon;
grant select, insert, delete on public.user_blocked_hosts to authenticated;

-- Account deletion: rows go with auth.users (on delete cascade).

commit;
