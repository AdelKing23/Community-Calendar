-- t295 live check of the Support alert trigger (t295_04). Always rolls back (ends with RAISE EXCEPTION).
do $t295$
declare r jsonb; owner uuid; org uuid := 'e17e7b74-8cf7-454e-8372-25a93ec9cb9d';
begin
  select owner_user_id into owner from public.business_profiles where id = org;
  perform set_config('request.jwt.claims', json_build_object('sub', owner, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  update public.business_profiles set about = coalesce(about,'') || ' (t295 test)' where id = org;
  update public.business_profiles set about = coalesce(about,'') || ' (t295 test 2)' where id = org;
  execute 'reset role';
  select jsonb_build_object(
    'audit_rows', (select count(*) from public.support_audit_events where entity_id = org and action = 'owner.business_profiles.public_details_changed'),
    'audit_keys', (select jsonb_agg(distinct k) from public.support_audit_events a, jsonb_object_keys(a.after_data) k where entity_id = org and action = 'owner.business_profiles.public_details_changed'),
    'support_notifications', (select count(*) from public.user_notifications where related_id = org and title = 'Organisation details changed'),
    'support_users_active', (select count(*) from public.support_users where is_active),
    'body', (select body from public.user_notifications where related_id = org and title = 'Organisation details changed' limit 1)
  ) into r;
  raise exception 'T295TEST_ROLLED_BACK %', r;
end
$t295$;
