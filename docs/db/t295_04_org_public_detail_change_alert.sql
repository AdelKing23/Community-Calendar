-- PREPARED ONLY (t295). NOT applied to live. Needs Isaac's OK before anyone runs it.
-- Project: fujngeynyosnplviyvbg. Run in the Supabase SQL editor as one script; it is wrapped in a transaction.
-- Audit M4: an approved organisation (and a published member page) can change its public name, description,
-- website, contact details and photos straight away, with no Support check. The apps rely on these edits going live,
-- so this does NOT block them. Instead every such change is recorded in the Support audit log (before/after) and
-- Support gets one in-app notification per organisation per hour, so they can review and act.
-- (A stricter option, if Isaac prefers: also lock the organisation NAME after approval so changing it needs Support.
--  That needs a small app change first, so it is not included here.)

begin;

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
  -- Support / service-role edits are already audited elsewhere.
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

  -- One unread heads-up per item per hour, to every active Support person.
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

commit;
