-- t302_02 (20 Nov 2026) – Listing edits stay behind Support review, now including a replacement photo.
-- Project fujngeynyosnplviyvbg. Authorised by Isaac (t302). Rollback: supabase/rollbacks/t302_02_listing_edit_review_photo_notify_rollback.sql
--
-- What already existed (unchanged): owners cannot UPDATE a published listing directly (RLS); they send an
-- event_change_requests row and the live listing only changes when Support runs support_apply_event_change_request.
-- This migration adds:
--   1. A private "pending-edits" photo folder: an owner may upload a replacement photo for their own live listing to
--      listing-images/<uid>/<event_id>/pending-edits/<file>. It is not linked to the listing, so the public cannot read
--      it (public read needs an event_images row); only the owner and Support can see it.
--   2. A check on new change requests: proposed_changes.new_image must point at that owner's pending-edits folder for
--      the same listing and the file must exist. Anything else in new_image is dropped.
--   3. support_apply_event_change_request also swaps in the new photo (cover image) on approval, and no longer wipes
--      the phone number when an edit doesn't mention it.
--   4. The owner gets an in-app (and push) notification when Support applies or rejects their request.
--   5. Published notices: their wording/photo can no longer be changed in place by the owner (apps never offered
--      this; it closes the API back door). Owners archive and post a new notice instead.

-- 1. Storage: upload replacement photos for own live listings into a pending-edits folder.
drop policy if exists "Users upload pending edit photos for own listings" on storage.objects;
create policy "Users upload pending edit photos for own listings" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'listing-images'
    and (storage.foldername(name))[1] = auth.uid()::text
    and (storage.foldername(name))[3] = 'pending-edits'
    and exists (
      select 1 from public.events e
      where e.id::text = lower((storage.foldername(objects.name))[2])
        and e.submitted_by = auth.uid()
        and e.status = any (array['published'::listing_status, 'approved_awaiting_payment'::listing_status])
    )
  );

-- 2. Validate the photo reference on new change requests.
create or replace function public.validate_event_change_request()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  img jsonb;
  path text;
begin
  if coalesce(auth.role(), '') = 'service_role' or public.current_user_is_support() then
    return new;
  end if;
  if new.proposed_changes ? 'new_image' then
    img := new.proposed_changes->'new_image';
    path := img->>'storage_path';
    if jsonb_typeof(img) <> 'object' or path is null
       or path !~ ('^' || new.requested_by::text || '/' || new.event_id::text || '/pending-edits/[A-Za-z0-9._-]+$') then
      raise exception 'The new photo must be uploaded for this listing first' using errcode = '42501';
    end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = 'listing-images' and o.name = path) then
      raise exception 'The new photo upload could not be found. Please try again.' using errcode = '22023';
    end if;
    new.proposed_changes := jsonb_set(new.proposed_changes, '{new_image}', jsonb_strip_nulls(jsonb_build_object(
      'storage_path', path,
      'width', case when (img->>'width') ~ '^[0-9]{1,5}$' then (img->>'width')::int end,
      'height', case when (img->>'height') ~ '^[0-9]{1,5}$' then (img->>'height')::int end,
      'mime_type', case when img->>'mime_type' in ('image/jpeg', 'image/png', 'image/heic', 'image/webp') then img->>'mime_type' else 'image/jpeg' end,
      'byte_size', case when (img->>'byte_size') ~ '^[0-9]{1,9}$' then (img->>'byte_size')::int end
    )));
  end if;
  return new;
end;
$function$;
revoke all on function public.validate_event_change_request() from public, anon, authenticated;

drop trigger if exists ab_validate_event_change_request on public.event_change_requests;
create trigger ab_validate_event_change_request
  before insert on public.event_change_requests
  for each row execute function public.validate_event_change_request();

-- 3. Apply: same as before, plus the photo swap and a phone-number fix.
create or replace function public.support_apply_event_change_request(p_change_request_id uuid, p_review_reason text, p_support_note text default null::text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  req public.event_change_requests%rowtype;
  ch jsonb;
  img jsonb;
  cover_id uuid;
begin
  if not public.current_user_is_support() then
    raise exception 'support_apply_event_change_request is support-only';
  end if;

  select * into req from public.event_change_requests where id = p_change_request_id for update;
  if not found then raise exception 'change request not found'; end if;
  if req.status is distinct from 'pending' then raise exception 'change request is not pending'; end if;

  ch := coalesce(req.proposed_changes, '{}'::jsonb);

  if req.change_type = 'removal_request' then
    update public.events set status = 'archived', updated_at = now() where id = req.event_id;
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
      contact_phone = case when ch ? 'contact_phone' then nullif(ch->>'contact_phone', '') else e.contact_phone end,
      contact_email = coalesce(ch->>'contact_email', e.contact_email),
      is_all_day = coalesce((ch->>'is_all_day')::boolean, e.is_all_day),
      updated_at = now()
    where e.id = req.event_id;

    img := ch->'new_image';
    if img is not null and img->>'storage_path' is not null then
      select ei.id into cover_id from public.event_images ei
       where ei.event_id = req.event_id order by ei.position, ei.created_at limit 1;
      if cover_id is not null then
        update public.event_images
           set storage_bucket = 'listing-images',
               storage_path = img->>'storage_path',
               mime_type = coalesce(img->>'mime_type', 'image/jpeg'),
               byte_size = (img->>'byte_size')::int,
               width = (img->>'width')::int,
               height = (img->>'height')::int,
               uploaded_by = req.requested_by,
               updated_at = now()
         where id = cover_id;
      else
        insert into public.event_images (event_id, uploaded_by, storage_bucket, storage_path, position, mime_type, byte_size, width, height)
        values (req.event_id, req.requested_by, 'listing-images', img->>'storage_path', 1,
                coalesce(img->>'mime_type', 'image/jpeg'), (img->>'byte_size')::int, (img->>'width')::int, (img->>'height')::int);
      end if;
    end if;
  end if;

  update public.event_change_requests
  set status = 'applied', review_reason = p_review_reason, support_note = p_support_note,
      reviewed_by = auth.uid(), reviewed_at = now(), applied_at = now(), updated_at = now()
  where id = p_change_request_id;
end;
$function$;

-- 4. Tell the owner when Support decides.
create or replace function public.notify_owner_on_change_request_decision()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  listing_title text;
  v_title text;
  v_body text;
  why text;
begin
  if old.status is distinct from 'pending' or new.status not in ('applied', 'approved', 'rejected') then
    return new;
  end if;
  select coalesce(nullif(btrim(e.title), ''), 'your listing') into listing_title from public.events e where e.id = new.event_id;
  listing_title := coalesce(listing_title, 'your listing');
  why := nullif(btrim(coalesce(new.support_note, '')), '');

  if new.status = 'rejected' then
    v_title := case when new.change_type = 'removal_request' then 'Removal request not approved' else 'Edit not approved' end;
    v_body := 'Support didn''t approve your ' || case when new.change_type = 'removal_request' then 'removal request' else 'changes' end
              || ' for "' || listing_title || '". The listing stays as it was.'
              || coalesce(' Note from Support: ' || why, '');
  else
    v_title := case when new.change_type = 'removal_request' then 'Listing removed' else 'Edit approved' end;
    v_body := case when new.change_type = 'removal_request'
                   then '"' || listing_title || '" is off the public board.'
                   else 'Your changes to "' || listing_title || '" are now live.' end
              || coalesce(' Note from Support: ' || why, '');
  end if;

  insert into public.user_notifications (user_id, title, body, notification_type, related_table, related_id)
  values (new.requested_by, v_title, left(v_body, 600), 'listing_review', 'events', new.event_id);
  return new;
end;
$function$;
revoke all on function public.notify_owner_on_change_request_decision() from public, anon, authenticated;

drop trigger if exists zz_notify_owner_on_change_request_decision on public.event_change_requests;
create trigger zz_notify_owner_on_change_request_decision
  after update of status on public.event_change_requests
  for each row execute function public.notify_owner_on_change_request_decision();

-- 5. Published notices: owners cannot rewrite them in place.
create or replace function public.guard_published_notice_content()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if auth.uid() is null or coalesce(auth.role(), '') = 'service_role' or public.current_user_is_support() then
    return new;
  end if;
  if old.status = 'published' and (
       new.title is distinct from old.title or new.summary is distinct from old.summary
       or new.body is distinct from old.body or new.template_style is distinct from old.template_style
       or new.hero_image_url is distinct from old.hero_image_url or new.image_urls is distinct from old.image_urls) then
    raise exception 'A published notice can''t be edited. Archive it and post a new one, or ask Support.' using errcode = '42501';
  end if;
  return new;
end;
$function$;
revoke all on function public.guard_published_notice_content() from public, anon, authenticated;

drop trigger if exists ac_guard_published_notice_content on public.member_notices;
create trigger ac_guard_published_notice_content
  before update on public.member_notices
  for each row execute function public.guard_published_notice_content();
