-- Rollback for t302_02_listing_edit_review_photo_notify.sql (run as one script).
-- Pending change requests that include a new photo keep their JSON; the old apply function simply ignores new_image.
begin;
drop trigger if exists ac_guard_published_notice_content on public.member_notices;
drop function if exists public.guard_published_notice_content();
drop trigger if exists zz_notify_owner_on_change_request_decision on public.event_change_requests;
drop function if exists public.notify_owner_on_change_request_decision();
drop trigger if exists ab_validate_event_change_request on public.event_change_requests;
drop function if exists public.validate_event_change_request();
drop policy if exists "Users upload pending edit photos for own listings" on storage.objects;
-- Restore the pre-t302 apply function (verbatim from the live snapshot, 20 Nov 2026):
CREATE OR REPLACE FUNCTION public.support_apply_event_change_request(p_change_request_id uuid, p_review_reason text, p_support_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  req public.event_change_requests%rowtype;
  ch jsonb;
begin
  if not public.current_user_is_support() then
    raise exception 'support_apply_event_change_request is support-only';
  end if;

  select * into req
  from public.event_change_requests
  where id = p_change_request_id
  for update;

  if not found then
    raise exception 'change request not found';
  end if;

  if req.status is distinct from 'pending' then
    raise exception 'change request is not pending';
  end if;

  ch := coalesce(req.proposed_changes, '{}'::jsonb);

  if req.change_type = 'removal_request' then
    update public.events
    set status = 'archived',
        updated_at = now()
    where id = req.event_id;
  else
    update public.events e
    set
      title = coalesce(ch->>'title', e.title),
      category = coalesce(ch->>'category', e.category),
      town = coalesce(ch->>'town', e.town),
      venue = coalesce(ch->>'venue', e.venue),
      start_at = coalesce((ch->>'start_at')::timestamptz, e.start_at),
      end_at = coalesce((ch->>'end_at')::timestamptz, e.end_at),
      price_label = coalesce(ch->>'price_label', e.price_label),
      is_free = coalesce((ch->>'is_free')::boolean, e.is_free),
      audience = coalesce(ch->>'audience', e.audience),
      short_description = coalesce(ch->>'short_description', e.short_description),
      long_description = coalesce(ch->>'long_description', e.long_description),
      contact_name = coalesce(ch->>'contact_name', e.contact_name),
      contact_phone = nullif(ch->>'contact_phone', ''),
      contact_email = coalesce(ch->>'contact_email', e.contact_email),
      is_all_day = coalesce((ch->>'is_all_day')::boolean, e.is_all_day),
      updated_at = now()
    where e.id = req.event_id;
  end if;

  update public.event_change_requests
  set
    status = 'applied',
    review_reason = p_review_reason,
    support_note = p_support_note,
    reviewed_by = auth.uid(),
    reviewed_at = now(),
    applied_at = now(),
    updated_at = now()
  where id = p_change_request_id;
end;
$function$;

commit;
