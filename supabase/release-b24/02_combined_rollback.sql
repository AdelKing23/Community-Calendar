-- Rollback for release-b24/01_combined_live_migration.sql: hardening first, then user_blocked_hosts. FILE ONLY; needs Isaac's exact yes.
-- WARNING: dropping user_blocked_hosts deletes people's account copies of their blocks (devices keep their own copy).
begin;

-- ===== undo part 2 =====
-- Rollback for 20261206120000_b24_hardening_gates.sql (restores the functions and views as they were before it).
-- FILE ONLY. Running it on live needs Isaac's exact yes.

drop trigger if exists ad_member_notice_gates on public.member_notices;
drop trigger if exists ae_guard_published_notice_delete on public.member_notices;
drop trigger if exists unfollow_on_block on public.user_blocked_hosts;
drop trigger if exists guard_follow_blocked on public.member_follows;
drop trigger if exists ab1_listing_limits on public.events;
drop trigger if exists ab_change_request_limits on public.event_change_requests;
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
    e.recurrence_until,
    e.is_all_day
   FROM (events e
     LEFT JOIN business_profiles bp ON ((bp.id = e.business_profile_id)))
  WHERE (org_is_publicly_visible(e.business_profile_id) AND ((e.status = 'published'::listing_status) AND (now() < event_archive_at(e.start_at, e.end_at, e.listing_kind, e.recurrence_interval, e.recurrence_until))));

create or replace view public.public_event_occurrences with (security_invoker = true) as
 WITH base AS (
         SELECT e.id,
            e.start_at,
            e.end_at,
            e.listing_kind,
            e.recurrence_interval,
            e.recurrence_until,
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
  WHERE (org_is_publicly_visible(e.business_profile_id) AND (((e.status = 'published'::listing_status) AND (now() < event_archive_at(e.start_at, e.end_at, e.listing_kind, e.recurrence_interval, e.recurrence_until))) OR ((e.listing_source = 'org_calendar'::text) AND (e.status = 'org_calendar'::listing_status) AND (e.visibility = 'public'::text) AND (e.end_at > now()) AND (e.start_at <= (now() + '14 days'::interval)))));

CREATE OR REPLACE FUNCTION public.enforce_listing_allowance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_start timestamptz; v_end timestamptz; v_allow integer := 0; u integer;
begin
  if new.business_profile_id is null
     or coalesce(new.listing_source, 'create') = 'org_calendar'
     or public.current_user_is_support()
     or coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;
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

CREATE OR REPLACE FUNCTION public.create_member_notice_notifications()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  member_name text;
begin
  if new.status <> 'published' then
    return new;
  end if;

  if tg_op = 'UPDATE' and old.status = 'published' then
    return new;
  end if;

  select bp.business_name
  into member_name
  from public.business_profiles bp
  where bp.id = new.business_profile_id;

  insert into public.user_notifications (
    user_id,
    title,
    body,
    notification_type,
    related_table,
    related_id
  )
  select
    mf.user_id,
    coalesce(member_name, 'A member') || ' posted a Notice',
    coalesce(nullif(new.summary, ''), new.title),
    'member_notice',
    'member_notices',
    new.id
  from public.member_follows mf
  where mf.business_profile_id = new.business_profile_id;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_event_report(p_event_id uuid, p_category text, p_details text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

  insert into public.support_requests (submitted_by, topic, listing_reference, message, status)
  values (
    v_uid,
    'Listing report',
    p_event_id::text,
    'Category: ' || v_cat
      || E'\nListing: ' || coalesce(v_title, '(untitled)') || ' (' || p_event_id::text || ')'
      || coalesce(E'\nDetails: ' || left(v_det, 2000), ''),
    'open'
  )
  returning id into v_id;

  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.support_transition_listing_moderation(p_event_id uuid, p_target_status listing_status, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.current_user_is_support() then
    raise exception 'Support access required'
      using errcode = '42501';
  end if;

  if p_target_status not in (
    'published'::public.listing_status,
    'rejected'::public.listing_status,
    'archived'::public.listing_status,
    'pending_review'::public.listing_status
  ) then
    raise exception 'Unsupported target status: %', p_target_status
      using errcode = '22023';
  end if;

  update public.events e
  set
    status = p_target_status,
    updated_at = now()
  where e.id = p_event_id;

  if not found then
    raise exception 'Listing not found: %', p_event_id
      using errcode = 'P0002';
  end if;
end;
$function$;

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
    reason_text := null;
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

drop function if exists public.submit_notice_report(uuid, text, text);
drop function if exists public.cc_report_limits(uuid, text, uuid);
drop function if exists public.enforce_member_notice_gates();
drop function if exists public.guard_published_notice_delete();
drop function if exists public.unfollow_on_block();
drop function if exists public.guard_follow_blocked();
drop function if exists public.enforce_listing_limits();
drop function if exists public.enforce_change_request_limits();
drop function if exists public.effective_recurrence_until(uuid, uuid, timestamptz, text, date);
drop function if exists public.listing_paid_through(uuid, uuid);
drop function if exists public.cc_notice_kind(text);
drop function if exists public.cc_notice_image_ok(text);
drop function if exists public.cc_nz_when(timestamptz);
drop function if exists public.cc_gate_exempt();
drop table if exists public.member_notice_publish_log;
-- events.moderation_reason is kept (holds takedown reasons); drop it by hand if really wanted:
-- alter table public.events drop column moderation_reason;
-- Follows removed because of a block are not restored.

-- ===== undo part 1 =====
-- Rollback for 20261203120000_b24_user_blocked_hosts.sql (FILE ONLY, not applied anywhere).
-- Safe with build 24 installed: the app falls back to device-only blocking when the table is gone.

drop table if exists public.user_blocked_hosts;

commit;
