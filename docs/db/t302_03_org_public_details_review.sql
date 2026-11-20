-- t302_03 (20 Nov 2026) – Approved organisations' public details wait for Support review before going live.
-- Project fujngeynyosnplviyvbg. Authorised by Isaac (t302). Rollback: supabase/rollbacks/t302_03_org_public_details_review_rollback.sql
--
-- Replaces t295_04 ("change goes live, Support is alerted"). Now, when the owner of an APPROVED organisation saves
-- a change to a public field, the live row keeps its current values and the change is parked in
-- public.org_profile_revisions (one pending revision per organisation, later saves replace it). Support sees the
-- before/after and approves (applied to the live rows) or rejects (live stays, owner told why).
-- Works for every app version: the existing save RPCs are unchanged; a BEFORE UPDATE trigger does the holding.
-- Only the owner and Support can read pending revisions (RLS); the public never sees them.

create table if not exists public.org_profile_revisions (
  id uuid primary key default gen_random_uuid(),
  business_profile_id uuid not null references public.business_profiles(id) on delete cascade,
  requested_by uuid references auth.users(id) on delete set null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  -- {"business": {col: new value}, "public": {col: new value}}
  proposed jsonb not null default '{}'::jsonb check (jsonb_typeof(proposed) = 'object'),
  -- the live values at the time of the (latest) save, same shape
  before_values jsonb not null default '{}'::jsonb check (jsonb_typeof(before_values) = 'object'),
  support_note text,
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists org_profile_revisions_one_pending
  on public.org_profile_revisions (business_profile_id) where status = 'pending';
create index if not exists org_profile_revisions_profile_idx on public.org_profile_revisions (business_profile_id, created_at desc);

alter table public.org_profile_revisions enable row level security;
revoke all on public.org_profile_revisions from anon, authenticated;
grant select on public.org_profile_revisions to authenticated;
grant all on public.org_profile_revisions to service_role;

drop policy if exists "Owners read own organisation revisions" on public.org_profile_revisions;
create policy "Owners read own organisation revisions" on public.org_profile_revisions
  for select to authenticated
  using (exists (select 1 from public.business_profiles bp
                 where bp.id = org_profile_revisions.business_profile_id and bp.owner_user_id = auth.uid()));
drop policy if exists "Support reads organisation revisions" on public.org_profile_revisions;
create policy "Support reads organisation revisions" on public.org_profile_revisions
  for select to authenticated
  using (public.current_user_is_support());

drop trigger if exists set_org_profile_revisions_updated_at on public.org_profile_revisions;
create trigger set_org_profile_revisions_updated_at
  before update on public.org_profile_revisions
  for each row execute function public.set_updated_at();

-- Which columns are "public" and therefore held for review.
create or replace function public.org_review_held_columns(p_table text)
returns text[]
language sql
immutable
set search_path to ''
as $function$
  select case p_table
    when 'business_profiles' then array['business_name', 'organisation_type', 'about', 'website',
      'hero_image_url', 'avatar_image_url', 'hero_image_position_x', 'hero_image_position_y',
      'avatar_image_position_x', 'avatar_image_position_y']
    when 'public_member_profiles' then array['display_name', 'area_scope_id', 'bio', 'public_contact_name',
      'public_contact_email', 'public_phone', 'public_location_text', 'public_address', 'public_website',
      'avatar_image_path', 'hero_image_path', 'avatar_image_position_x', 'avatar_image_position_y',
      'hero_image_position_x', 'hero_image_position_y']
    else array[]::text[] end
$function$;

create or replace function public.hold_org_public_changes()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  held text[] := public.org_review_held_columns(tg_table_name);
  part text := case tg_table_name when 'business_profiles' then 'business' else 'public' end;
  o jsonb := to_jsonb(old);
  n jsonb := to_jsonb(new);
  diff jsonb := '{}'::jsonb;
  prior jsonb := '{}'::jsonb;
  restore jsonb := '{}'::jsonb;
  c text;
  is_live boolean;
  rev public.org_profile_revisions%rowtype;
  label text;
begin
  if auth.uid() is null or coalesce(auth.role(), '') = 'service_role' or public.current_user_is_support() then
    return new;
  end if;

  if tg_table_name = 'business_profiles' then
    is_live := old.status = 'approved';
  else
    is_live := (o->>'published_at') is not null;
  end if;
  if not is_live then
    return new;
  end if;

  foreach c in array held loop
    if (n->c) is distinct from (o->c) then
      diff := diff || jsonb_build_object(c, n->c);
      prior := prior || jsonb_build_object(c, o->c);
    end if;
    restore := restore || jsonb_build_object(c, o->c);
  end loop;

  if diff = '{}'::jsonb then
    return new;
  end if;

  -- Keep the live values; publication / contact-confirmation state also stays as it was.
  if tg_table_name = 'public_member_profiles' then
    restore := restore || jsonb_build_object(
      'public_slug', o->'public_slug', 'published_at', o->'published_at',
      'public_contact_revision', o->'public_contact_revision',
      'public_contact_confirmed_revision', o->'public_contact_confirmed_revision',
      'public_contact_confirmed_at', o->'public_contact_confirmed_at');
  end if;
  new := jsonb_populate_record(new, restore);

  select * into rev from public.org_profile_revisions
   where business_profile_id = old.id and status = 'pending' for update;
  if found then
    update public.org_profile_revisions
       set proposed = (proposed - part) || jsonb_build_object(part, diff),
           before_values = (before_values - part) || jsonb_build_object(part, prior),
           requested_by = auth.uid()
     where id = rev.id;
  else
    insert into public.org_profile_revisions (business_profile_id, requested_by, proposed, before_values)
    values (old.id, auth.uid(), jsonb_build_object(part, diff), jsonb_build_object(part, prior));
  end if;

  insert into public.support_audit_events (actor_user_id, action, entity_table, entity_id, before_data, after_data, reason)
  values (auth.uid(), 'owner.' || tg_table_name || '.public_details_submitted', tg_table_name, old.id, prior, diff,
          'Owner submitted public detail changes; held for Support review.');

  if not exists (
    select 1 from public.user_notifications un
    where un.related_table = 'business_profiles' and un.related_id = old.id
      and un.read_at is null and un.created_at > now() - interval '1 hour'
      and un.title = 'Organisation changes to review'
  ) then
    label := coalesce((select bp.business_name from public.business_profiles bp where bp.id = old.id), 'An organisation');
    insert into public.user_notifications (user_id, title, body, notification_type, related_table, related_id)
    select su.user_id, 'Organisation changes to review',
           label || ' wants to change its public details. They stay hidden until you approve them in Support.',
           'general', 'business_profiles', old.id
    from public.support_users su
    where su.is_active and su.user_id is not null;
  end if;

  return new;
end;
$function$;
revoke all on function public.hold_org_public_changes() from public, anon, authenticated;

drop trigger if exists zy_hold_org_public_changes on public.business_profiles;
create trigger zy_hold_org_public_changes
  before update on public.business_profiles
  for each row execute function public.hold_org_public_changes();
drop trigger if exists zy_hold_org_public_changes on public.public_member_profiles;
create trigger zy_hold_org_public_changes
  before update on public.public_member_profiles
  for each row execute function public.hold_org_public_changes();

-- t295_04's "goes live and alerts Support" triggers are replaced by the hold above.
drop trigger if exists zz_alert_support_public_detail_change on public.business_profiles;
drop trigger if exists zz_alert_support_public_detail_change on public.public_member_profiles;

-- Support decision.
create or replace function public.support_review_org_profile_revision(p_revision_id uuid, p_approve boolean, p_support_note text default null)
returns public.org_profile_revisions
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  rev public.org_profile_revisions%rowtype;
  bp public.business_profiles%rowtype;
  pm public.public_member_profiles%rowtype;
  b jsonb;
  p jsonb;
  owner_id uuid;
  note text := nullif(btrim(coalesce(p_support_note, '')), '');
  contact_cols text[] := array['public_contact_name', 'public_contact_email', 'public_phone',
                               'public_location_text', 'public_address', 'public_website'];
  new_rev uuid;
begin
  if not public.current_user_is_support() then
    raise exception 'Support only' using errcode = '42501';
  end if;
  select * into rev from public.org_profile_revisions where id = p_revision_id for update;
  if not found then raise exception 'Revision not found'; end if;
  if rev.status <> 'pending' then raise exception 'This change has already been reviewed'; end if;
  if not p_approve and note is null then raise exception 'Add a short reason for the owner'; end if;

  select * into bp from public.business_profiles where id = rev.business_profile_id for update;
  owner_id := bp.owner_user_id;

  if p_approve then
    b := rev.proposed->'business';
    if b is not null and b <> '{}'::jsonb then
      bp := jsonb_populate_record(bp, b);
      update public.business_profiles
         set business_name = bp.business_name, organisation_type = bp.organisation_type, about = bp.about,
             website = bp.website, hero_image_url = bp.hero_image_url, avatar_image_url = bp.avatar_image_url,
             hero_image_position_x = bp.hero_image_position_x, hero_image_position_y = bp.hero_image_position_y,
             avatar_image_position_x = bp.avatar_image_position_x, avatar_image_position_y = bp.avatar_image_position_y
       where id = bp.id;
    end if;

    p := rev.proposed->'public';
    if p is not null and p <> '{}'::jsonb then
      select * into pm from public.public_member_profiles where id = rev.business_profile_id for update;
      if found then
        pm := jsonb_populate_record(pm, p);
        new_rev := case when exists (select 1 from jsonb_object_keys(p) k where k = any (contact_cols))
                        then gen_random_uuid() else pm.public_contact_revision end;
        update public.public_member_profiles
           set display_name = pm.display_name, area_scope_id = pm.area_scope_id, bio = pm.bio,
               public_contact_name = pm.public_contact_name, public_contact_email = pm.public_contact_email,
               public_phone = pm.public_phone, public_location_text = pm.public_location_text,
               public_address = pm.public_address, public_website = pm.public_website,
               avatar_image_path = pm.avatar_image_path, hero_image_path = pm.hero_image_path,
               avatar_image_position_x = pm.avatar_image_position_x, avatar_image_position_y = pm.avatar_image_position_y,
               hero_image_position_x = pm.hero_image_position_x, hero_image_position_y = pm.hero_image_position_y,
               -- The owner submitted these contact choices and Support approved them.
               public_contact_revision = new_rev,
               public_contact_confirmed_revision = case when new_rev is distinct from pm.public_contact_revision
                                                        then new_rev else pm.public_contact_confirmed_revision end,
               public_contact_confirmed_at = case when new_rev is distinct from pm.public_contact_revision
                                                  then now() else pm.public_contact_confirmed_at end
         where id = pm.id;
      end if;
    end if;
  end if;

  update public.org_profile_revisions
     set status = case when p_approve then 'approved' else 'rejected' end,
         support_note = note, reviewed_by = auth.uid(), reviewed_at = now()
   where id = rev.id
  returning * into rev;

  perform public.log_support_audit_event(
    case when p_approve then 'support.org_profile_revisions.approve' else 'support.org_profile_revisions.reject' end,
    'org_profile_revisions', rev.id, rev.before_values, rev.proposed, coalesce(note, 'approved'));

  if owner_id is not null then
    insert into public.user_notifications (user_id, title, body, notification_type, related_table, related_id)
    values (owner_id,
            case when p_approve then 'Organisation changes approved' else 'Organisation changes not approved' end,
            left(case when p_approve
                      then 'Your updated organisation details are now live.'
                      else 'Support didn''t approve your organisation changes, so your page still shows the previous details.' end
                 || coalesce(' Note from Support: ' || note, ''), 600),
            'membership_decision', 'business_profiles', rev.business_profile_id);
  end if;
  return rev;
end;
$function$;
revoke all on function public.support_review_org_profile_revision(uuid, boolean, text) from public, anon;
grant execute on function public.support_review_org_profile_revision(uuid, boolean, text) to authenticated;

-- Owner can withdraw their pending change (live details were never touched).
create or replace function public.owner_withdraw_org_profile_revision(p_revision_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  update public.org_profile_revisions r
     set status = 'withdrawn'
   where r.id = p_revision_id and r.status = 'pending'
     and exists (select 1 from public.business_profiles bp where bp.id = r.business_profile_id and bp.owner_user_id = auth.uid());
  if not found then raise exception 'No pending change to withdraw'; end if;
end;
$function$;
revoke all on function public.owner_withdraw_org_profile_revision(uuid) from public, anon;
grant execute on function public.owner_withdraw_org_profile_revision(uuid) to authenticated;
