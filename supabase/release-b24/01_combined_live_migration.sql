-- Coast Calendar build 24: ONE combined live release migration.
-- = migrations/20261203120000_b24_user_blocked_hosts.sql + migrations/20261206120000_b24_hardening_gates.sql, in one transaction.
-- STATUS: FILE ONLY. NOT APPLIED. Running it on Coast Calendar Supabase (fujngeynyosnplviyvbg) needs Isaac's exact yes.
-- Before running: take the backup in release-b24/BACKUP_AND_RUN_PLAN.md and run release-b24/00_live_readonly_check.sql;
-- stop if any fingerprint there doesn't match (the migration replaces those views/functions with the versions it was tested against).
-- Rollback: release-b24/02_combined_rollback.sql
-- If both individual migrations are later recorded in supabase_migrations, do not also run them; this file is idempotent anyway.

begin;

-- ===== part 1: user_blocked_hosts =====
-- Build 24 (App Review Guideline 1.2): account copy of a person's blocked hosts.
-- STATUS: FILE ONLY. NOT APPLIED to any live database. Needs Isaac's exact yes before it is run on
-- Coast Calendar Supabase (fujngeynyosnplviyvbg).
-- The iOS app (build 24) syncs to this table when signed in. Until it exists, the app gets a 404/PGRST205 and
-- quietly stays device-only, so applying it before or after build 24 is live are both safe.
-- Tested on a throwaway local Postgres on the box only (see coast-calendar-review/SOURCES_LOG.md).
-- Rollback: supabase/rollbacks/20261203120000_b24_user_blocked_hosts_rollback.sql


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

-- ===== part 2: hardening gates =====
-- Build 24 hardening gates (Isaac's yes 6 Dec 2026 11:54am NZDT to BUILD LOCALLY ONLY).
-- STATUS: FILE ONLY. NOT APPLIED to any live database. Applying it to Coast Calendar Supabase
-- (fujngeynyosnplviyvbg) needs Isaac's separate exact yes, together with 20261203120000_b24_user_blocked_hosts.sql
-- (this file needs that table, so apply that one first).
-- Tested only on the box practice copy of the live structure (stress-test/backend). See stress-test/HARDENING_PLAN.md.
-- Rollback: supabase/rollbacks/20261206120000_b24_hardening_gates_rollback.sql
--
-- What it does (organisations only; Support, the server and the "Coast Calendar support" host are exempt):
--  1. Notices: 1 letter (weekly_letter) + 1 notice (notice_board / photo_update) per rolling 7 days per organisation,
--     counted in a publish log that archiving or deleting does not undo. Size limits. Published notices can't be deleted by owners.
--  2. Repeating listings run while the organisation's plan is active. If the plan lapses, dates after the paid period stop
--     showing publicly (hidden at read time, nothing deleted; they come back on resubscribe). Still one slot per series.
--  3. Allowance check takes a per-organisation lock, so simultaneous creates can't go over the plan.
--  5. Blocking an organisation removes the person's Belong, and notices skip people who blocked that organisation.
--  6. Report a notice (new submit_notice_report).
--  7. Report limits: 1 per person per listing/notice, 5 per person per hour.
--  8. Takedown reason saved on the listing and audit, and sent to the owner.
--  9. Text, date and duration limits on listings and edit requests. 10. Planning dates: max 20 upcoming, within 12 months.
-- Private planning dates stay visible to the organisation, its Belong members and Support (Isaac, 6 Dec) - unchanged here.
-- Errors: message 'cc_gate_<name>' (stable code), hint = the exact sentence shown to the person (app build 24 shows P0001 hints).


-- ---------- shared ----------
create or replace function public.cc_gate_exempt()
returns boolean language sql stable security definer set search_path to 'public' as $$
  select auth.uid() is null
      or coalesce(auth.role(), '') = 'service_role'
      or public.current_user_is_support()
$$;
revoke all on function public.cc_gate_exempt() from public, anon;
grant execute on function public.cc_gate_exempt() to authenticated, service_role;

create or replace function public.cc_nz_when(p_ts timestamptz)
returns text language sql stable set search_path to 'public' as $$
  select trim(to_char(p_ts at time zone 'Pacific/Auckland', 'FMDay FMDD FMMonth "at" FMHH12:MI'))
         || lower(to_char(p_ts at time zone 'Pacific/Auckland', 'am'))
$$;

-- ---------- 1. notices and letters ----------
create table if not exists public.member_notice_publish_log (
  id uuid primary key default gen_random_uuid(),
  business_profile_id uuid not null references public.business_profiles(id) on delete cascade,
  notice_id uuid,                      -- no FK on purpose: deleting the notice must not give the slot back
  kind text not null check (kind in ('letter', 'notice')),
  published_at timestamptz not null default now()
);
create index if not exists member_notice_publish_log_bp_idx
  on public.member_notice_publish_log (business_profile_id, kind, published_at desc);
alter table public.member_notice_publish_log enable row level security;
drop policy if exists "Owners read own notice publish log" on public.member_notice_publish_log;
create policy "Owners read own notice publish log" on public.member_notice_publish_log
  for select to authenticated
  using (exists (select 1 from public.business_profiles bp
                 where bp.id = member_notice_publish_log.business_profile_id and bp.owner_user_id = (select auth.uid()))
         or public.current_user_is_support());
revoke all on public.member_notice_publish_log from anon, authenticated;
grant select on public.member_notice_publish_log to authenticated;

create or replace function public.cc_notice_kind(p_template text)
returns text language sql immutable as $$
  select case when p_template = 'weekly_letter' then 'letter' else 'notice' end
$$;

create or replace function public.cc_notice_image_ok(p_url text)
returns boolean language sql immutable as $$
  select p_url is null or btrim(p_url) = ''
      or p_url !~* '^[a-z][a-z0-9+.-]*://'                                         -- a storage path
      or p_url ~* '^https://[a-z0-9-]+\.supabase\.co/storage/v1/object/'           -- our storage
      or p_url ~* '^https://([a-z0-9-]+\.)?coastcalendar\.nz/'
$$;

create or replace function public.enforce_member_notice_gates()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare
  v_kind text;
  v_last timestamptz;
  v_photos int;
  v_publishing boolean;
begin
  if public.cc_gate_exempt() then
    return new;
  end if;

  -- size limits (on insert, or when the field changes)
  if (tg_op = 'INSERT' or new.title is distinct from old.title) and char_length(btrim(new.title)) > 80 then
    raise exception using errcode = 'P0001', message = 'cc_gate_notice_title_length',
      hint = 'Keep the title to 80 characters or fewer.';
  end if;
  if (tg_op = 'INSERT' or new.summary is distinct from old.summary) and char_length(coalesce(new.summary, '')) > 160 then
    raise exception using errcode = 'P0001', message = 'cc_gate_notice_summary_length',
      hint = 'Keep the summary to 160 characters or fewer. It''s what shows in the phone alert.';
  end if;
  if (tg_op = 'INSERT' or new.body is distinct from old.body) and char_length(coalesce(new.body, '')) > 2000 then
    raise exception using errcode = 'P0001', message = 'cc_gate_notice_body_length',
      hint = 'Keep the message to 2,000 characters or fewer.';
  end if;
  if tg_op = 'INSERT' or new.image_urls is distinct from old.image_urls or new.hero_image_url is distinct from old.hero_image_url then
    select count(distinct u) into v_photos
      from unnest(new.image_urls || coalesce(array[nullif(btrim(new.hero_image_url), '')], '{}'::text[])) u
     where nullif(btrim(u), '') is not null;
    if v_photos > 3 then
      raise exception using errcode = 'P0001', message = 'cc_gate_notice_photo_count',
        hint = 'A notice can have up to 3 photos.';
    end if;
    if not public.cc_notice_image_ok(new.hero_image_url)
       or exists (select 1 from unnest(new.image_urls) u where not public.cc_notice_image_ok(u)) then
      raise exception using errcode = 'P0001', message = 'cc_gate_notice_photo_source',
        hint = 'Photos must be uploaded from your phone or computer, not linked from another website.';
    end if;
  end if;
  if (tg_op = 'INSERT' or new.ends_at is distinct from old.ends_at or new.status is distinct from old.status)
     and new.ends_at > coalesce(new.published_at, now()) + interval '30 days' then
    raise exception using errcode = 'P0001', message = 'cc_gate_notice_too_long_running',
      hint = 'A notice can show for up to 30 days.';
  end if;

  -- weekly cap, counted when it is published
  v_publishing := new.status = 'published' and (tg_op = 'INSERT' or old.status is distinct from 'published');
  if v_publishing then
    v_kind := public.cc_notice_kind(new.template_style);
    perform pg_advisory_xact_lock(hashtextextended('cc_notice:' || new.business_profile_id::text, 0));
    select max(l.published_at) into v_last
      from public.member_notice_publish_log l
     where l.business_profile_id = new.business_profile_id
       and l.kind = v_kind
       and l.published_at > now() - interval '7 days';
    if v_last is not null then
      raise exception using errcode = 'P0001',
        message = 'cc_gate_' || v_kind || '_weekly_limit',
        detail  = 'next_at=' || to_char((v_last + interval '7 days') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        hint    = case v_kind
                    when 'letter' then 'You''ve already posted a weekly letter in the last 7 days. You can post your next one on '
                    else 'You''ve already posted a notice in the last 7 days. You can post your next one on ' end
                  || public.cc_nz_when(v_last + interval '7 days') || '.';
    end if;
    insert into public.member_notice_publish_log (business_profile_id, notice_id, kind)
    values (new.business_profile_id, new.id, v_kind);
  end if;
  return new;
end $$;

drop trigger if exists ad_member_notice_gates on public.member_notices;
create trigger ad_member_notice_gates
  before insert or update on public.member_notices
  for each row execute function public.enforce_member_notice_gates();

create or replace function public.guard_published_notice_delete()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if public.cc_gate_exempt() or old.status <> 'published' then
    return old;
  end if;
  -- account / organisation deletion cascades are allowed
  if not exists (select 1 from public.business_profiles bp where bp.id = old.business_profile_id) then
    return old;
  end if;
  raise exception using errcode = 'P0001', message = 'cc_gate_notice_delete_published',
    hint = 'A published notice can''t be deleted. Archive it instead, or ask Support.';
end $$;

drop trigger if exists ae_guard_published_notice_delete on public.member_notices;
create trigger ae_guard_published_notice_delete
  before delete on public.member_notices
  for each row execute function public.guard_published_notice_delete();

-- 5b. notices skip people who blocked the organisation (body otherwise unchanged)
create or replace function public.create_member_notice_notifications()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare
  member_name text;
begin
  if new.status <> 'published' then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status = 'published' then
    return new;
  end if;

  select bp.business_name into member_name
  from public.business_profiles bp
  where bp.id = new.business_profile_id;

  insert into public.user_notifications (user_id, title, body, notification_type, related_table, related_id)
  select mf.user_id,
         coalesce(member_name, 'A member') || ' posted a Notice',
         coalesce(nullif(new.summary, ''), new.title),
         'member_notice', 'member_notices', new.id
  from public.member_follows mf
  where mf.business_profile_id = new.business_profile_id
    and not exists (select 1 from public.user_blocked_hosts b
                    where b.user_id = mf.user_id and b.blocked_id = new.business_profile_id);
  return new;
end $$;

-- 5a. blocking an organisation also cancels Belong
create or replace function public.unfollow_on_block()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.blocked_kind = 'organisation' then
    delete from public.member_follows mf
     where mf.user_id = new.user_id and mf.business_profile_id = new.blocked_id;
  end if;
  return new;
end $$;

drop trigger if exists unfollow_on_block on public.user_blocked_hosts;
create trigger unfollow_on_block
  after insert on public.user_blocked_hosts
  for each row execute function public.unfollow_on_block();

-- belonging to an organisation you have blocked is refused (unblock first)
create or replace function public.guard_follow_blocked()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if exists (select 1 from public.user_blocked_hosts b
             where b.user_id = new.user_id and b.blocked_id = new.business_profile_id) then
    raise exception using errcode = 'P0001', message = 'cc_gate_follow_blocked',
      hint = 'You''ve blocked this organisation. Unblock it in Settings > Blocked hosts to belong again.';
  end if;
  return new;
end $$;

drop trigger if exists guard_follow_blocked on public.member_follows;
create trigger guard_follow_blocked
  before insert on public.member_follows
  for each row execute function public.guard_follow_blocked();

-- existing follows of organisations a person already blocked
delete from public.member_follows mf
 using public.user_blocked_hosts b
 where b.user_id = mf.user_id and b.blocked_id = mf.business_profile_id and b.blocked_kind = 'organisation';

-- ---------- 3. allowance lock ----------
create or replace function public.enforce_listing_allowance()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
declare v_start timestamptz; v_end timestamptz; v_allow integer := 0; u integer;
begin
  if new.business_profile_id is null
     or coalesce(new.listing_source, 'create') = 'org_calendar'
     or public.current_user_is_support()
     or coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;
  -- one create at a time per organisation, so simultaneous requests can't both see a free slot
  perform pg_advisory_xact_lock(hashtextextended('cc_allowance:' || new.business_profile_id::text, 0));
  select f.period_start, f.period_end, f.allowance into v_start, v_end, v_allow
  from public.listing_allowance_for(new.business_profile_id) f;   -- no active plan: stays 0
  u := public.listing_allowance_used(new.business_profile_id, v_start);
  if u >= coalesce(v_allow, 0) then
    raise exception using
      errcode = 'P0001',
      message = 'listing_allowance_reached',
      detail  = 'resets_at=' || coalesce(to_char(v_end at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), ''),
      hint    = case when v_end is null
                     then 'You''ve used this period''s listing allowance. It resets when your plan renews.'
                     else 'You''ve used this period''s listing allowance. It resets on '
                          || to_char(v_end at time zone 'Pacific/Auckland', 'FMDD FMMonth YYYY')
                          || ' when your plan renews.' end;
  end if;
  return new;
end $function$;

-- ---------- 9 + 10. listing limits and planning dates ----------
create or replace function public.enforce_listing_limits()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare
  v_ins boolean := tg_op = 'INSERT';
  v_n int;
begin
  if public.cc_gate_exempt() then
    return new;
  end if;
  if (v_ins or new.title is distinct from old.title) and char_length(btrim(new.title)) > 100 then
    raise exception using errcode = 'P0001', message = 'cc_gate_title_length', hint = 'Title can be up to 100 characters.';
  end if;
  if (v_ins or new.short_description is distinct from old.short_description) and char_length(coalesce(new.short_description, '')) > 280 then
    raise exception using errcode = 'P0001', message = 'cc_gate_summary_length', hint = 'The short description can be up to 280 characters.';
  end if;
  if (v_ins or new.long_description is distinct from old.long_description) and char_length(coalesce(new.long_description, '')) > 5000 then
    raise exception using errcode = 'P0001', message = 'cc_gate_details_length', hint = 'The full description can be up to 5,000 characters.';
  end if;
  if (v_ins or new.venue is distinct from old.venue) and char_length(coalesce(new.venue, '')) > 150 then
    raise exception using errcode = 'P0001', message = 'cc_gate_venue_length', hint = 'The venue can be up to 150 characters.';
  end if;
  if (v_ins or new.contact_name is distinct from old.contact_name) and char_length(coalesce(new.contact_name, '')) > 100 then
    raise exception using errcode = 'P0001', message = 'cc_gate_contact_name_length', hint = 'The contact name can be up to 100 characters.';
  end if;
  if (v_ins or new.contact_phone is distinct from old.contact_phone) and char_length(coalesce(new.contact_phone, '')) > 30 then
    raise exception using errcode = 'P0001', message = 'cc_gate_phone_length', hint = 'The phone number can be up to 30 characters.';
  end if;
  if (v_ins or new.contact_email is distinct from old.contact_email)
     and nullif(btrim(coalesce(new.contact_email, '')), '') is not null
     and (btrim(new.contact_email) !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' or char_length(new.contact_email) > 254) then
    raise exception using errcode = 'P0001', message = 'cc_gate_contact_email', hint = 'Enter a real email address, like name@example.com.';
  end if;
  if (v_ins or new.start_at is distinct from old.start_at) and new.start_at < now() - interval '1 day' then
    raise exception using errcode = 'P0001', message = 'cc_gate_past_start', hint = 'Pick a date that hasn''t passed.';
  end if;
  if new.listing_kind = 'event' and (v_ins or new.start_at is distinct from old.start_at or new.end_at is distinct from old.end_at)
     and new.end_at - new.start_at > interval '14 days' then
    raise exception using errcode = 'P0001', message = 'cc_gate_duration', hint = 'A listing can run for up to 14 days. For longer, create more than one.';
  end if;

  if coalesce(new.listing_source, 'create') = 'org_calendar' and new.business_profile_id is not null then
    if (v_ins or new.start_at is distinct from old.start_at) and new.start_at > now() + interval '12 months' then
      raise exception using errcode = 'P0001', message = 'cc_gate_planning_horizon', hint = 'Planning dates can be up to 12 months ahead.';
    end if;
    if v_ins then
      perform pg_advisory_xact_lock(hashtextextended('cc_planning:' || new.business_profile_id::text, 0));
      select count(*) into v_n from public.events e
       where e.business_profile_id = new.business_profile_id
         and e.listing_source = 'org_calendar' and e.status = 'org_calendar' and e.end_at >= now();
      if v_n >= 20 then
        raise exception using errcode = 'P0001', message = 'cc_gate_planning_cap', hint = 'You can keep up to 20 planning dates. Remove an old one to add another.';
      end if;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists ab1_listing_limits on public.events;
create trigger ab1_listing_limits
  before insert or update on public.events
  for each row execute function public.enforce_listing_limits();

-- edit requests: same text and date limits (Support applies them as itself, so check on the way in)
create or replace function public.enforce_change_request_limits()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare
  ch jsonb := coalesce(new.proposed_changes, '{}'::jsonb);
  v_start timestamptz; v_end timestamptz;
  e public.events%rowtype;
begin
  if public.cc_gate_exempt() or new.change_type = 'removal_request' then
    return new;
  end if;
  select * into e from public.events where id = new.event_id;
  if char_length(coalesce(ch->>'title', '')) > 100 then
    raise exception using errcode = 'P0001', message = 'cc_gate_title_length', hint = 'Title can be up to 100 characters.';
  end if;
  if char_length(coalesce(ch->>'short_description', '')) > 280 then
    raise exception using errcode = 'P0001', message = 'cc_gate_summary_length', hint = 'The short description can be up to 280 characters.';
  end if;
  if char_length(coalesce(ch->>'long_description', '')) > 5000 then
    raise exception using errcode = 'P0001', message = 'cc_gate_details_length', hint = 'The full description can be up to 5,000 characters.';
  end if;
  if char_length(coalesce(ch->>'venue', '')) > 150 or char_length(coalesce(ch->>'contact_name', '')) > 100
     or char_length(coalesce(ch->>'contact_phone', '')) > 30 then
    raise exception using errcode = 'P0001', message = 'cc_gate_field_length', hint = 'One of the details is too long. Shorten it and try again.';
  end if;
  if nullif(btrim(coalesce(ch->>'contact_email', '')), '') is not null
     and btrim(ch->>'contact_email') !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception using errcode = 'P0001', message = 'cc_gate_contact_email', hint = 'Enter a real email address, like name@example.com.';
  end if;
  v_start := coalesce((ch->>'start_at')::timestamptz, e.start_at);
  v_end := coalesce((ch->>'end_at')::timestamptz, e.end_at);
  if ch ? 'start_at' and v_start < now() - interval '1 day' then
    raise exception using errcode = 'P0001', message = 'cc_gate_past_start', hint = 'Pick a date that hasn''t passed.';
  end if;
  if coalesce(e.listing_kind, 'event') = 'event' and v_end - v_start > interval '14 days' then
    raise exception using errcode = 'P0001', message = 'cc_gate_duration', hint = 'A listing can run for up to 14 days. For longer, create more than one.';
  end if;
  return new;
end $$;

drop trigger if exists ab_change_request_limits on public.event_change_requests;
create trigger ab_change_request_limits
  before insert on public.event_change_requests
  for each row execute function public.enforce_change_request_limits();

-- ---------- 2. repeating listings run while subscribed ----------
-- Paid-through time for an organisation's listings: open-ended while the plan is active (or for Support / no organisation),
-- otherwise the end of the last paid period. Nothing is deleted; resubscribing makes the later dates show again.
create or replace function public.listing_paid_through(p_business_profile_id uuid, p_submitted_by uuid)
returns timestamptz language sql stable security definer set search_path to 'public' as $$
  select case
    when p_business_profile_id is null then 'infinity'::timestamptz
    when exists (select 1 from public.support_users su where su.user_id = p_submitted_by and su.is_active) then 'infinity'::timestamptz
    when public.member_profile_has_active_subscription(p_business_profile_id) then 'infinity'::timestamptz
    else coalesce((select max(s.current_period_end) from public.business_subscriptions s
                   where s.business_profile_id = p_business_profile_id), '-infinity'::timestamptz)
  end
$$;
revoke all on function public.listing_paid_through(uuid, uuid) from public;
grant execute on function public.listing_paid_through(uuid, uuid) to anon, authenticated, service_role;

-- The last date a repeating listing shows publicly. One-offs and paid-up series: unchanged.
-- Lapsed: the original first date always stays; later dates stop at the last paid day.
create or replace function public.effective_recurrence_until(
  p_business_profile_id uuid, p_submitted_by uuid, p_start timestamptz, p_interval text, p_until date)
returns date language plpgsql stable security definer set search_path to 'public' as $$
declare
  t timestamptz;
  first_day date := public.nz_local_date(p_start);
begin
  if p_interval is null then
    return p_until;
  end if;
  t := public.listing_paid_through(p_business_profile_id, p_submitted_by);
  if t = 'infinity'::timestamptz then
    return p_until;
  end if;
  if t = '-infinity'::timestamptz then
    return first_day;
  end if;
  return greatest(first_day, least(coalesce(p_until, 'infinity'::date), public.nz_local_date(t)));
end $$;
revoke all on function public.effective_recurrence_until(uuid, uuid, timestamptz, text, date) from public;
grant execute on function public.effective_recurrence_until(uuid, uuid, timestamptz, text, date) to anon, authenticated, service_role;

-- views: repeating dates follow effective_recurrence_until (one-offs unchanged)
create or replace view public.public_events as
 SELECT e.id,
    e.title,
    e.category,
    e.town,
    e.location_display_name,
    e.venue,
    e.start_at,
    e.end_at,
    e.price_label,
    e.is_free,
    e.audience,
    e.short_description,
    e.long_description,
    e.contact_name,
    e.contact_phone,
    e.contact_email,
    e.business_profile_id,
    e.is_featured,
    e.is_paid_push,
    e.status,
    e.listing_kind,
    e.poll_question,
    e.poll_options,
    e.poll_allows_custom_answer,
    e.unverified_user_listing,
    e.created_at,
    e.updated_at,
    bp.business_name AS organisation_name,
    (now() >= listing_finished_at(e.start_at, e.end_at, e.listing_kind)) AS is_finished,
    listing_finished_at(e.start_at, e.end_at, e.listing_kind) AS finished_at,
    listing_archive_at(e.start_at, e.end_at, e.listing_kind) AS archive_at,
    e.recurrence_interval,
    public.effective_recurrence_until(e.business_profile_id, e.submitted_by, e.start_at, e.recurrence_interval, public.effective_recurrence_until(e.business_profile_id, e.submitted_by, e.start_at, e.recurrence_interval, e.recurrence_until)) AS recurrence_until,
    e.is_all_day
   FROM (events e
     LEFT JOIN business_profiles bp ON ((bp.id = e.business_profile_id)))
  WHERE (org_is_publicly_visible(e.business_profile_id) AND ((e.status = 'published'::listing_status) AND (now() < event_archive_at(e.start_at, e.end_at, e.listing_kind, e.recurrence_interval, public.effective_recurrence_until(e.business_profile_id, e.submitted_by, e.start_at, e.recurrence_interval, e.recurrence_until)))));

create or replace view public.public_event_occurrences with (security_invoker = true) as
 WITH base AS (
         SELECT e.id,
            e.start_at,
            e.end_at,
            e.listing_kind,
            e.recurrence_interval,
            public.effective_recurrence_until(e.business_profile_id, e.submitted_by, e.start_at, e.recurrence_interval, public.effective_recurrence_until(e.business_profile_id, e.submitted_by, e.start_at, e.recurrence_interval, e.recurrence_until)) AS recurrence_until,
            e.recurrence_skips,
            (e.end_at - e.start_at) AS dur,
                CASE e.recurrence_interval
                    WHEN 'weekly'::text THEN 520
                    WHEN 'fortnightly'::text THEN 260
                    WHEN 'monthly'::text THEN 240
                    WHEN 'yearly'::text THEN 50
                    ELSE 0
                END AS max_n
           FROM events e
          WHERE (e.status = 'published'::listing_status)
        ), occ AS (
         SELECT b.id AS event_id,
            g.n,
            series_occurrence_start(b.start_at, b.recurrence_interval, g.n) AS occ_start,
            b.dur,
            b.listing_kind,
            b.end_at AS base_end,
            b.recurrence_interval,
            b.recurrence_until,
            b.recurrence_skips
           FROM (base b
             CROSS JOIN LATERAL generate_series(0, b.max_n) g(n))
        )
 SELECT event_id,
    (((event_id)::text || ':'::text) || n) AS occurrence_id,
    n AS occurrence_index,
    occ_start AS start_at,
        CASE
            WHEN (n = 0) THEN base_end
            ELSE (occ_start + dur)
        END AS end_at,
    (now() >= listing_finished_at(occ_start,
        CASE
            WHEN (n = 0) THEN base_end
            ELSE (occ_start + dur)
        END, listing_kind)) AS is_finished,
    listing_archive_at(occ_start,
        CASE
            WHEN (n = 0) THEN base_end
            ELSE (occ_start + dur)
        END, listing_kind) AS archive_at
   FROM occ o
  WHERE (((recurrence_until IS NULL) OR (nz_local_date(occ_start) <= recurrence_until)) AND (NOT (nz_local_date(occ_start) = ANY (recurrence_skips))) AND (occ_start <= (now() + '1 year 1 mon'::interval)) AND (now() < listing_archive_at(occ_start,
        CASE
            WHEN (n = 0) THEN base_end
            ELSE (occ_start + dur)
        END, listing_kind)));

create or replace view public.published_event_location_targets as
 SELECT t.event_id,
    ls.slug AS location_slug,
    t.target_type,
    t.sort_order
   FROM ((event_location_targets t
     JOIN location_scopes ls ON ((ls.id = t.location_scope_id)))
     JOIN events e ON ((e.id = t.event_id)))
  WHERE (org_is_publicly_visible(e.business_profile_id) AND (((e.status = 'published'::listing_status) AND (now() < event_archive_at(e.start_at, e.end_at, e.listing_kind, e.recurrence_interval, public.effective_recurrence_until(e.business_profile_id, e.submitted_by, e.start_at, e.recurrence_interval, e.recurrence_until)))) OR ((e.listing_source = 'org_calendar'::text) AND (e.status = 'org_calendar'::listing_status) AND (e.visibility = 'public'::text) AND (e.end_at > now()) AND (e.start_at <= (now() + '14 days'::interval)))));

-- ---------- 6 + 7. reports: notices can be reported; limits ----------
create or replace function public.cc_report_limits(p_uid uuid, p_topic text, p_ref uuid)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('cc_report:' || p_uid::text, 0));
  if exists (select 1 from public.support_requests r
             where r.submitted_by = p_uid and r.topic = p_topic and r.listing_reference = p_ref::text) then
    raise exception using errcode = 'P0001', message = 'cc_gate_report_duplicate',
      hint = 'You''ve already reported this one. Support will look at it.';
  end if;
  if (select count(*) from public.support_requests r
      where r.submitted_by = p_uid and r.topic in ('Listing report', 'Notice report')
        and r.created_at > now() - interval '1 hour') >= 5 then
    raise exception using errcode = 'P0001', message = 'cc_gate_report_rate',
      hint = 'You''ve sent a lot of reports in a short time. Please try again in an hour.';
  end if;
end $$;
revoke all on function public.cc_report_limits(uuid, text, uuid) from public, anon, authenticated;

create or replace function public.submit_event_report(p_event_id uuid, p_category text, p_details text default null)
returns uuid language plpgsql security definer set search_path to 'public' as $function$
declare
  v_uid   uuid := auth.uid();
  v_title text;
  v_id    uuid;
  v_cat   text := lower(btrim(coalesce(p_category, '')));
  v_det   text := nullif(btrim(coalesce(p_details, '')), '');
begin
  if v_uid is null then
    raise exception 'Sign in to report a listing.' using errcode = '42501';
  end if;
  if v_cat not in ('wrong_or_outdated','spam_or_scam','unsafe_or_harmful',
                   'inappropriate_content','wrong_location','other') then
    raise exception 'Unknown report category: %', p_category using errcode = '22023';
  end if;
  select e.title into v_title from public.events e where e.id = p_event_id;
  if not found then
    raise exception 'Listing not found.' using errcode = 'P0002';
  end if;
  perform public.cc_report_limits(v_uid, 'Listing report', p_event_id);
  insert into public.support_requests (submitted_by, topic, listing_reference, message, status)
  values (v_uid, 'Listing report', p_event_id::text,
    'Category: ' || v_cat
      || E'\nListing: ' || coalesce(v_title, '(untitled)') || ' (' || p_event_id::text || ')'
      || coalesce(E'\nDetails: ' || left(v_det, 2000), ''),
    'open')
  returning id into v_id;
  return v_id;
end;
$function$;

create or replace function public.submit_notice_report(p_notice_id uuid, p_category text, p_details text default null)
returns uuid language plpgsql security definer set search_path to 'public' as $$
declare
  v_uid   uuid := auth.uid();
  v_title text;
  v_org   text;
  v_id    uuid;
  v_cat   text := lower(btrim(coalesce(p_category, '')));
  v_det   text := nullif(btrim(coalesce(p_details, '')), '');
begin
  if v_uid is null then
    raise exception 'Sign in to report a notice.' using errcode = '42501';
  end if;
  if v_cat not in ('wrong_or_outdated','spam_or_scam','unsafe_or_harmful',
                   'inappropriate_content','wrong_location','other') then
    raise exception 'Unknown report category: %', p_category using errcode = '22023';
  end if;
  select n.title, bp.business_name into v_title, v_org
    from public.member_notices n join public.business_profiles bp on bp.id = n.business_profile_id
   where n.id = p_notice_id;
  if not found then
    raise exception 'Notice not found.' using errcode = 'P0002';
  end if;
  perform public.cc_report_limits(v_uid, 'Notice report', p_notice_id);
  insert into public.support_requests (submitted_by, topic, listing_reference, message, status)
  values (v_uid, 'Notice report', p_notice_id::text,
    'Category: ' || v_cat
      || E'\nNotice: ' || coalesce(v_title, '(untitled)') || ' (' || p_notice_id::text || ')'
      || E'\nOrganisation: ' || coalesce(v_org, '(unknown)')
      || coalesce(E'\nDetails: ' || left(v_det, 2000), ''),
    'open')
  returning id into v_id;
  return v_id;
end $$;
revoke all on function public.submit_notice_report(uuid, text, text) from public, anon;
grant execute on function public.submit_notice_report(uuid, text, text) to authenticated, service_role;

-- ---------- 8. takedown reason saved and sent to the owner ----------
alter table public.events add column if not exists moderation_reason text
  check (moderation_reason is null or char_length(moderation_reason) <= 500);

create or replace function public.support_transition_listing_moderation(p_event_id uuid, p_target_status listing_status, p_reason text default null)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare
  v_old   public.listing_status;
  v_owner uuid;
  v_title text;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_takedown boolean;
begin
  if not public.current_user_is_support() then
    raise exception 'Support access required' using errcode = '42501';
  end if;
  if p_target_status not in ('published'::public.listing_status, 'rejected'::public.listing_status,
                             'archived'::public.listing_status, 'pending_review'::public.listing_status) then
    raise exception 'Unsupported target status: %', p_target_status using errcode = '22023';
  end if;

  select e.status, e.submitted_by, e.title into v_old, v_owner, v_title
    from public.events e where e.id = p_event_id for update;
  if not found then
    raise exception 'Listing not found: %', p_event_id using errcode = 'P0002';
  end if;

  v_takedown := v_old = 'published'::public.listing_status
                and p_target_status in ('rejected'::public.listing_status, 'archived'::public.listing_status);
  if v_takedown then
    v_reason := left(coalesce(v_reason, 'It doesn''t meet the Coast Calendar listing guidelines.'), 500);
  end if;

  update public.events e
     set status = p_target_status,
         moderation_reason = case when v_takedown or p_target_status = 'rejected'::public.listing_status
                                  then coalesce(v_reason, e.moderation_reason)
                                  when p_target_status = 'published'::public.listing_status then null
                                  else e.moderation_reason end,
         updated_at = now()
   where e.id = p_event_id;

  if v_takedown and v_owner is not null
     and not exists (select 1 from public.support_users su where su.user_id = v_owner and su.is_active) then
    insert into public.user_notifications (user_id, title, body, notification_type, related_table, related_id)
    values (v_owner, 'Your listing was taken down',
            'Your listing "' || left(coalesce(v_title, 'Untitled'), 100) || '" was taken down by Support. Reason: '
              || v_reason || case when v_reason ~ '[.!?]$' then '' else '.' end
              || ' You can contact Support if you think this is a mistake.',
            'listing_review', 'events', p_event_id);
  end if;
end;
$function$;

-- audit keeps Support's takedown reason
CREATE OR REPLACE FUNCTION public.audit_support_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  action_name text;
  reason_text text;
begin
  if not public.current_user_is_support()
     and coalesce(auth.role(), '') <> 'service_role' then
    return new;
  end if;

  if tg_table_name = 'events' then
    action_name := 'support.events.update';
    reason_text := case when new.moderation_reason is distinct from old.moderation_reason then new.moderation_reason end;
  elsif tg_table_name = 'event_change_requests' then
    action_name := 'support.event_change_requests.update';
    reason_text := coalesce(new.support_note, old.support_note);
  elsif tg_table_name = 'support_requests' then
    action_name := 'support.support_requests.update';
    reason_text := coalesce(new.support_note, old.support_note);
  elsif tg_table_name = 'business_profiles' then
    action_name := 'support.business_profiles.update';
    reason_text := coalesce(new.rejection_reason, new.suspension_reason, old.rejection_reason, old.suspension_reason);
  else
    action_name := 'support.' || tg_table_name || '.update';
    reason_text := null;
  end if;

  perform public.log_support_audit_event(
    action_name,
    tg_table_name,
    new.id,
    to_jsonb(old),
    to_jsonb(new),
    reason_text
  );

  return new;
end;
$function$;

commit;
