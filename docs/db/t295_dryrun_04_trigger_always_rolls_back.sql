do $t295$
declare r jsonb; owner uuid; org uuid := 'e17e7b74-8cf7-454e-8372-25a93ec9cb9d';
begin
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
