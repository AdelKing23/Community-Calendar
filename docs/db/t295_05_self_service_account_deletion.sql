-- PREPARED ONLY (t295). NOT applied to live. Needs Isaac's OK before anyone runs it.
-- Project: fujngeynyosnplviyvbg. Run in the Supabase SQL editor as one script; it is wrapped in a transaction.
-- Audit M5 (App Store 5.1.1(v)): let people delete their own account in the app straight away.
-- Pairs with the edge function update in supabase/functions/complete-account-deletion/index.ts (self-service path),
-- which must be deployed AFTER this SQL. The only change here is who may run the existing scrub function:
-- Support (as before) or the service role (the edge function, server-side only). Grants are unchanged.

begin;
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
  -- t295: Support, or the service role (used ONLY by the complete-account-deletion edge function's self-service
  -- path, after it has pinned the request to the signed-in caller's own account).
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

  -- de-identify retained financial rows (kept 7 years for NZ tax): drop the Apple account token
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

commit;
-- Then deploy: supabase functions deploy complete-account-deletion  (verify_jwt stays ON)
