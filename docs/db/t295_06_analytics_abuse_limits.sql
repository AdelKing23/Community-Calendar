-- PREPARED ONLY (t295). NOT applied to live. Needs Isaac's OK before anyone runs it.
-- Project: fujngeynyosnplviyvbg. Run in the Supabase SQL editor as one script; it is wrapped in a transaction.
-- Audit M8: the public "views this week" and listing insight counters (sold in the Boost + insights plan) could be
-- inflated by anyone, and counted hidden listings. This keeps the same functions and grants but:
--   * only counts published listings,
--   * limits each session/account to 3 of the same action per listing per day,
--   * caps app opens at 20 per session per day,
--   * drops oversized extra data.
-- Honest limit: someone deliberately making new session ids each time can still add counts; a full fix needs
-- per-IP limiting in an edge function (listed as a later item).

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

  -- t295 (audit M8): only count listings the public can actually see, quietly ignore anything else.
  if not exists (select 1 from public.events e where e.id = p_event_id and e.status = 'published'::listing_status) then
    return;
  end if;

  -- t295: signed-out calls must carry a session id so they can be limited.
  if auth.uid() is null and nullif(trim(coalesce(p_session_id, '')), '') is null then
    return;
  end if;

  -- t295: at most 3 of the same action per listing per session (or account) per day.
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

  -- t295: cap the size of the extra data (2 KB); larger payloads are dropped, the count still goes in.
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
    -- t295 (audit M8): one session can add at most 20 opens a day to "views this week".
    opens = least(public.app_open_analytics_daily.opens + 1, 20),
    last_opened_at = now();

  return public.get_weekly_app_open_count();
end;
$function$;

create index if not exists event_analytics_events_dedupe_idx
  on public.event_analytics_events (event_id, event_type, occurred_at desc);
commit;
