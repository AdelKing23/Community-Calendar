-- t302_05: safe clean-up of storage photos left unused after a listing or org edit is approved/rejected.
-- Project fujngeynyosnplviyvbg. This file only adds a log table and READ-ONLY candidate / dry-run functions.
-- Actual removal must go through the Storage API (storage.objects has protect_objects_delete, so SQL can't delete),
-- which is done by the edge function `storage-orphan-cleanup` (deploy + daily schedule: t302_06, needs Isaac's go-ahead).
--
-- A photo is only a candidate when ALL of these hold ("provably unreferenced"):
--  * it is in listing-images or member-images, and the file is older than the grace period (default 7 days);
--  * it is edit-related: under a .../pending-edits/... path, or named in a decided listing change request,
--    a decided org revision, or a Support audit entry (i.e. it was a before/after photo of an edit);
--  * no pending change request or pending org revision mentions it;
--  * no decided change request / revision mentions it with a decision newer than the grace period;
--  * NO column of type text/varchar/json/jsonb/text[] in ANY public table mentions its path
--    (substring match, so full URLs count too). Only history columns are ignored: support_audit_events
--    before/after data, event_analytics_events.metadata, and this log. New columns added later protect automatically.
-- The edge function re-checks with this same function immediately before each removal.

begin;

create table if not exists public.storage_cleanup_log (
  id bigint generated always as identity primary key,
  run_id uuid not null,
  mode text not null check (mode in ('dry_run', 'delete')),
  bucket_id text not null,
  object_name text not null,
  object_created_at timestamptz,
  reason text,
  outcome text not null default 'would_remove' check (outcome in ('would_remove', 'removed', 'failed', 'skipped')),
  error text,
  logged_at timestamptz not null default now()
);
create index if not exists storage_cleanup_log_run_idx on public.storage_cleanup_log (run_id);
alter table public.storage_cleanup_log enable row level security;
drop policy if exists "Support reads storage cleanup log" on public.storage_cleanup_log;
create policy "Support reads storage cleanup log" on public.storage_cleanup_log
  for select to authenticated using (public.current_user_is_support());
revoke all on public.storage_cleanup_log from anon, authenticated;
grant select on public.storage_cleanup_log to authenticated;

create or replace function public.storage_orphan_candidates(p_grace interval default interval '7 days')
returns table (bucket_id text, object_name text, object_created_at timestamptz, reason text)
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_grace interval := greatest(coalesce(p_grace, interval '7 days'), interval '7 days'); -- never below 7 days
  v_cutoff timestamptz := now() - v_grace;
  v_names text[];
  v_col record;
  v_keep text[];
begin
  -- 1. edit-related, old enough
  select array_agg(o.name) into v_names
  from storage.objects o
  where o.bucket_id in ('listing-images', 'member-images')
    and o.created_at < v_cutoff
    and coalesce(o.updated_at, o.created_at) < v_cutoff
    and (
      o.name ~ '/pending-edits/'
      or exists (select 1 from public.event_change_requests r where r.status <> 'pending' and position(o.name in r.proposed_changes::text) > 0)
      or exists (select 1 from public.org_profile_revisions v where v.status <> 'pending' and (position(o.name in v.proposed::text) > 0 or position(o.name in coalesce(v.before_values::text, '')) > 0))
      or exists (select 1 from public.support_audit_events a where position(o.name in coalesce(a.before_data::text, '') || coalesce(a.after_data::text, '')) > 0)
    );
  if v_names is null then return; end if;

  -- 2. pending edits, or edits decided inside the grace period, keep their photos
  select array_agg(n) into v_names from unnest(v_names) n
  where not exists (select 1 from public.event_change_requests r
                    where position(n in r.proposed_changes::text) > 0
                      and (r.status = 'pending' or coalesce(r.reviewed_at, r.applied_at, r.updated_at) >= v_cutoff))
    and not exists (select 1 from public.org_profile_revisions v
                    where (position(n in v.proposed::text) > 0 or position(n in coalesce(v.before_values::text, '')) > 0)
                      and (v.status = 'pending' or coalesce(v.reviewed_at, v.updated_at) >= v_cutoff));
  if v_names is null then return; end if;

  -- 3. any other mention anywhere in public tables keeps it
  for v_col in
    select c.table_name, c.column_name
    from information_schema.columns c
    join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name and t.table_type = 'BASE TABLE'
    where c.table_schema = 'public'
      and (c.data_type in ('text', 'character varying', 'json', 'jsonb') or (c.data_type = 'ARRAY' and c.udt_name in ('_text', '_varchar')))
      and not (c.table_name = 'support_audit_events' and c.column_name in ('before_data', 'after_data'))
      and not (c.table_name = 'event_analytics_events' and c.column_name = 'metadata')
      and c.table_name not in ('storage_cleanup_log', 'event_change_requests', 'org_profile_revisions')
  loop
    execute format('select array_agg(n) from unnest($1) n where exists (select 1 from public.%I x where position(n in x.%I::text) > 0)', v_col.table_name, v_col.column_name)
      into v_keep using v_names;
    if v_keep is not null then
      select array_agg(n) into v_names from unnest(v_names) n where n <> all (v_keep);
      if v_names is null then return; end if;
    end if;
  end loop;

  return query
  select o.bucket_id::text, o.name::text, o.created_at,
         case when o.name ~ '/pending-edits/' then 'pending-edit photo no longer used'
              else 'replaced photo from a decided edit' end
  from storage.objects o
  where o.bucket_id in ('listing-images', 'member-images') and o.name = any (v_names)
  order by o.created_at;
end;
$$;

create or replace function public.storage_cleanup_dry_run(p_grace interval default interval '7 days')
returns table (run_id uuid, would_remove integer)
language plpgsql
security definer
set search_path to 'public'
as $$
declare v_run uuid := gen_random_uuid(); v_n integer;
begin
  insert into public.storage_cleanup_log (run_id, mode, bucket_id, object_name, object_created_at, reason, outcome)
  select v_run, 'dry_run', c.bucket_id, c.object_name, c.object_created_at, c.reason, 'would_remove'
  from public.storage_orphan_candidates(p_grace) c;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    insert into public.storage_cleanup_log (run_id, mode, bucket_id, object_name, reason, outcome)
    values (v_run, 'dry_run', '-', '-', 'nothing eligible', 'skipped');
  end if;
  return query select v_run, v_n;
end;
$$;

-- Used by the edge function to record each Storage API removal.
create or replace function public.storage_cleanup_record(p_run_id uuid, p_bucket text, p_name text, p_outcome text, p_error text default null)
returns void
language sql
security definer
set search_path to 'public'
as $$
  insert into public.storage_cleanup_log (run_id, mode, bucket_id, object_name, outcome, error)
  values (p_run_id, 'delete', p_bucket, p_name, p_outcome, p_error);
$$;

revoke all on function public.storage_orphan_candidates(interval) from public, anon, authenticated;
revoke all on function public.storage_cleanup_dry_run(interval) from public, anon, authenticated;
revoke all on function public.storage_cleanup_record(uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function public.storage_orphan_candidates(interval) to service_role;
grant execute on function public.storage_cleanup_dry_run(interval) to service_role;
grant execute on function public.storage_cleanup_record(uuid, text, text, text, text) to service_role;

commit;
