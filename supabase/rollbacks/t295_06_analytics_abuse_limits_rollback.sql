-- Rollback for t295_06: restore the previous analytics functions (the extra index is harmless; dropped too).
begin;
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
    opens = public.app_open_analytics_daily.opens + 1,
    last_opened_at = now();

  return public.get_weekly_app_open_count();
end;
$function$;

drop index if exists public.event_analytics_events_dedupe_idx;
commit;
