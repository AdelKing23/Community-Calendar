-- t295 live check of t295_03..06. Always rolls back (ends with RAISE EXCEPTION).
do $t295$
declare r jsonb; ev uuid;
begin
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
