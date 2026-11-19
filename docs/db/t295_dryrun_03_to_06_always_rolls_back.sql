do $t295$
declare r jsonb; ev uuid;
begin
  execute $q$


alter policy "Users update own listing images" on storage.objects
  using (
    bucket_id = 'listing-images'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.events e
      where e.id::text = lower((storage.foldername(objects.name))[2])
        and e.submitted_by = auth.uid()
        and e.status = any (array['pending_review'::listing_status, 'org_calendar'::listing_status])
    )
  )
  with check (
    bucket_id = 'listing-images'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.events e
      where e.id::text = lower((storage.foldername(objects.name))[2])
        and e.submitted_by = auth.uid()
        and e.status = any (array['pending_review'::listing_status, 'org_calendar'::listing_status])
    )
  );

alter policy "Users delete own listing images" on storage.objects
  using (
    bucket_id = 'listing-images'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.events e
      where e.id::text = lower((storage.foldername(objects.name))[2])
        and e.submitted_by = auth.uid()
        and e.status = any (array['pending_review'::listing_status, 'approved_awaiting_payment'::listing_status,
                                  'rejected'::listing_status, 'archived'::listing_status, 'org_calendar'::listing_status])
    )
  );


$q$;
  execute $q$


create or replace function public.alert_support_on_public_detail_change()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  ignored text[] := array['updated_at', 'last_opened_at', 'hero_image_position_x', 'hero_image_position_y',
                          'avatar_image_position_x', 'avatar_image_position_y', 'reviewed_at', 'reviewed_by'];
  before_data jsonb := '{}'::jsonb;
  after_data jsonb := '{}'::jsonb;
  k text;
  is_live boolean;
  label text;
begin
  if auth.uid() is null or coalesce(auth.role(), '') = 'service_role' or public.current_user_is_support() then
    return new;
  end if;

  if tg_table_name = 'business_profiles' then
    is_live := old.status = 'approved';
  else
    is_live := (to_jsonb(old)->>'published_at') is not null;
  end if;
  if not is_live then
    return new;
  end if;

  for k in select jsonb_object_keys(to_jsonb(new)) loop
    if k = any (ignored) then continue; end if;
    if (to_jsonb(old)->k) is distinct from (to_jsonb(new)->k) then
      before_data := before_data || jsonb_build_object(k, to_jsonb(old)->k);
      after_data := after_data || jsonb_build_object(k, to_jsonb(new)->k);
    end if;
  end loop;
  if after_data = '{}'::jsonb then
    return new;
  end if;

  insert into public.support_audit_events (actor_user_id, action, entity_table, entity_id, before_data, after_data, reason)
  values (auth.uid(), 'owner.' || tg_table_name || '.public_details_changed', tg_table_name, new.id, before_data, after_data,
          'Owner changed live public details; Support review suggested.');

  if not exists (
    select 1 from public.user_notifications n
    where n.related_table = tg_table_name and n.related_id = new.id
      and n.read_at is null and n.created_at > now() - interval '1 hour'
      and n.title = 'Organisation details changed'
  ) then
    label := coalesce(
      (select bp.business_name from public.business_profiles bp where bp.id = new.id),
      'An organisation');
    insert into public.user_notifications (user_id, title, body, notification_type, related_table, related_id)
    select su.user_id, 'Organisation details changed',
           label || ' changed its public details (' || (select string_agg(key, ', ') from jsonb_object_keys(after_data) key) || '). Please check they are still OK.',
           'general', tg_table_name, new.id
    from public.support_users su
    where su.is_active;
  end if;

  return new;
end;
$function$;

revoke all on function public.alert_support_on_public_detail_change() from public, anon, authenticated;

drop trigger if exists zz_alert_support_public_detail_change on public.business_profiles;
create trigger zz_alert_support_public_detail_change
  after update on public.business_profiles
  for each row execute function public.alert_support_on_public_detail_change();

drop trigger if exists zz_alert_support_public_detail_change on public.public_member_profiles;
create trigger zz_alert_support_public_detail_change
  after update on public.public_member_profiles
  for each row execute function public.alert_support_on_public_detail_change();

$q$;
  execute $q$


CREATE OR REPLACE FUNCTION public.support_complete_account_deletion(p_request_id uuid, p_support_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  req public.support_requests%rowtype;
  target_user uuid;
begin
  if not (public.current_user_is_support() or coalesce(auth.role(), '') = 'service_role') then
    raise exception 'not authorized';
  end if;
  select * into req from public.support_requests where id = p_request_id for update;
  if not found then raise exception 'request not found'; end if;
  if lower(coalesce(req.topic, '')) not like '%deletion%' then
    raise exception 'not an account deletion request';
  end if;
  target_user := req.submitted_by;
  if target_user is null then raise exception 'request has no submitted_by'; end if;

  update public.business_subscriptions
     set apple_original_transaction_id = null, status = 'expired', updated_at = now()
   where owner_user_id = target_user;

  update public.apple_iap_transactions set app_account_token = null, updated_at = now()
   where purchaser_user_id = target_user and app_account_token is not null;

  update public.public_member_profiles p
     set published_at = null, public_contact_name = null, public_contact_email = null,
         public_phone = null, public_address = null, public_location_text = null, bio = null
   where p.id in (select bp.id from public.business_profiles bp where bp.owner_user_id = target_user);

  update public.business_profiles
     set status = 'archived', contact_name = null,
         contact_email = 'deleted+' || id::text || '@invalid',
         phone = null, address = null, website = null, about = null, updated_at = now()
   where owner_user_id = target_user;

  update public.events
     set status = 'archived', contact_name = null, contact_phone = null, contact_email = null, updated_at = now()
   where submitted_by = target_user;

  delete from public.user_push_tokens         where user_id = target_user;
  delete from public.user_notifications       where user_id = target_user;
  delete from public.notice_reads             where user_id = target_user;
  delete from public.member_notice_dismissals where user_id = target_user;
  delete from public.user_welcome_dismissals  where user_id = target_user;
  delete from public.member_follows           where user_id = target_user;
  delete from public.user_event_engagements   where user_id = target_user;
  delete from public.user_profiles            where user_id = target_user;
  update public.member_notices set status = 'archived', archived_at = now()
   where owner_user_id = target_user and status <> 'archived';

  update public.support_requests
     set status = 'closed',
         support_note = coalesce(nullif(trim(p_support_note), ''), support_note,
           'Account deletion completed: personal details removed, member page unpublished, push tokens removed.'),
         updated_at = now()
   where id = p_request_id;
end;
$function$;


$q$;
  execute $q$


CREATE OR REPLACE FUNCTION public.record_event_analytics(p_event_id uuid, p_event_type text, p_source text DEFAULT NULL::text, p_location_scope_slug text DEFAULT NULL::text, p_session_id text DEFAULT NULL::text, p_metadata jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  analytics_day date := current_date;
begin
  if p_event_type not in (
    'impression',
    'detail_view',
    'interested',
    'going',
    'save',
    'share',
    'poll_answer',
    'promotion_impression'
  ) then
    raise exception 'Unsupported analytics event type: %', p_event_type;
  end if;

  if jsonb_typeof(coalesce(p_metadata, '{}'::jsonb)) <> 'object' then
    raise exception 'Analytics metadata must be a JSON object';
  end if;

  if not exists (select 1 from public.events e where e.id = p_event_id) then
    raise exception 'Unknown event id: %', p_event_id;
  end if;

  if not exists (select 1 from public.events e where e.id = p_event_id and e.status = 'published'::listing_status) then
    return;
  end if;

  if auth.uid() is null and nullif(trim(coalesce(p_session_id, '')), '') is null then
    return;
  end if;

  if (
    select count(*) from public.event_analytics_events a
    where a.event_id = p_event_id
      and a.event_type = p_event_type
      and a.occurred_at >= date_trunc('day', now())
      and (
        (auth.uid() is not null and a.actor_id = auth.uid())
        or (auth.uid() is null and a.session_id = nullif(trim(coalesce(p_session_id, '')), ''))
      )
  ) >= 3 then
    return;
  end if;

  if pg_column_size(coalesce(p_metadata, '{}'::jsonb)) > 2048 then
    p_metadata := '{}'::jsonb;
  end if;

  insert into public.event_analytics_events (
    event_id,
    actor_id,
    session_id,
    event_type,
    source,
    location_scope_slug,
    metadata
  )
  values (
    p_event_id,
    auth.uid(),
    nullif(trim(coalesce(p_session_id, '')), ''),
    p_event_type,
    nullif(trim(coalesce(p_source, '')), ''),
    nullif(trim(coalesce(p_location_scope_slug, '')), ''),
    coalesce(p_metadata, '{}'::jsonb)
  );

  insert into public.event_analytics_daily (
    event_id,
    day,
    impressions,
    detail_views,
    interested_taps,
    going_taps,
    save_taps,
    share_taps,
    poll_answers,
    promotion_impressions
  )
  values (
    p_event_id,
    analytics_day,
    case when p_event_type = 'impression' then 1 else 0 end,
    case when p_event_type = 'detail_view' then 1 else 0 end,
    case when p_event_type = 'interested' then 1 else 0 end,
    case when p_event_type = 'going' then 1 else 0 end,
    case when p_event_type = 'save' then 1 else 0 end,
    case when p_event_type = 'share' then 1 else 0 end,
    case when p_event_type = 'poll_answer' then 1 else 0 end,
    case when p_event_type = 'promotion_impression' then 1 else 0 end
  )
  on conflict (event_id, day)
  do update set
    impressions = public.event_analytics_daily.impressions + excluded.impressions,
    detail_views = public.event_analytics_daily.detail_views + excluded.detail_views,
    interested_taps = public.event_analytics_daily.interested_taps + excluded.interested_taps,
    going_taps = public.event_analytics_daily.going_taps + excluded.going_taps,
    save_taps = public.event_analytics_daily.save_taps + excluded.save_taps,
    share_taps = public.event_analytics_daily.share_taps + excluded.share_taps,
    poll_answers = public.event_analytics_daily.poll_answers + excluded.poll_answers,
    promotion_impressions = public.event_analytics_daily.promotion_impressions + excluded.promotion_impressions,
    updated_at = now();
end;
$function$;

CREATE OR REPLACE FUNCTION public.record_app_open(p_session_id text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  clean_session_id text := nullif(trim(coalesce(p_session_id, '')), '');
begin
  if clean_session_id is null or length(clean_session_id) < 8 or length(clean_session_id) > 128 then
    raise exception 'Invalid app analytics session id';
  end if;

  insert into public.app_open_analytics_daily (
    day,
    session_id,
    opens
  )
  values (
    current_date,
    clean_session_id,
    1
  )
  on conflict (day, session_id)
  do update set
    opens = least(public.app_open_analytics_daily.opens + 1, 20),
    last_opened_at = now();

  return public.get_weekly_app_open_count();
end;
$function$;

create index if not exists event_analytics_events_dedupe_idx
  on public.event_analytics_events (event_id, event_type, occurred_at desc);
$q$;
  select id into ev from public.events where status = 'published' limit 1;
  execute 'set local role anon';
  perform public.record_app_open('t295-test-session-abc') from generate_series(1,25);
  perform public.record_event_analytics(ev, 'detail_view', 't295test', null, 't295-test-session-abc', '{}'::jsonb) from generate_series(1,5);
  execute 'reset role';
  select jsonb_build_object(
    'app_opens_capped', (select opens from public.app_open_analytics_daily where session_id='t295-test-session-abc' and day=current_date),
    'detail_views_recorded', (select count(*) from public.event_analytics_events where session_id='t295-test-session-abc'),
    'storage_update_policy_has_status', (select qual like '%pending_review%' from pg_policies where schemaname='storage' and policyname='Users update own listing images'),
    'storage_delete_policy_has_status', (select qual like '%org_calendar%' from pg_policies where schemaname='storage' and policyname='Users delete own listing images'),
    'deletion_fn_allows_service_role', (pg_get_functiondef('public.support_complete_account_deletion(uuid,text)'::regprocedure) like '%service_role%'),
    'alert_triggers', (select count(*) from pg_trigger where tgname='zz_alert_support_public_detail_change'),
    'dedupe_index', (select count(*) from pg_indexes where indexname='event_analytics_events_dedupe_idx')
  ) into r;
  raise exception 'T295TEST_ROLLED_BACK %', r;
end
$t295$;
