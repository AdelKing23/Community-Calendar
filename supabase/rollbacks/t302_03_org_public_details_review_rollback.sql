-- Rollback for t302_03_org_public_details_review.sql (run as one script).
-- Goes back to t295_04 behaviour: owner edits go live straight away and Support is alerted.
-- WARNING: dropping the table discards any pending (unapproved) organisation changes. Export them first:
--   select * from public.org_profile_revisions where status = 'pending';
begin;
drop trigger if exists zy_hold_org_public_changes on public.business_profiles;
drop trigger if exists zy_hold_org_public_changes on public.public_member_profiles;
drop function if exists public.hold_org_public_changes();
drop function if exists public.support_review_org_profile_revision(uuid, boolean, text);
drop function if exists public.owner_withdraw_org_profile_revision(uuid);
drop table if exists public.org_profile_revisions;
drop function if exists public.org_review_held_columns(text);
-- Re-create the t295_04 alert triggers (the function public.alert_support_on_public_detail_change() was kept).
drop trigger if exists zz_alert_support_public_detail_change on public.business_profiles;
create trigger zz_alert_support_public_detail_change
  after update on public.business_profiles
  for each row execute function public.alert_support_on_public_detail_change();
drop trigger if exists zz_alert_support_public_detail_change on public.public_member_profiles;
create trigger zz_alert_support_public_detail_change
  after update on public.public_member_profiles
  for each row execute function public.alert_support_on_public_detail_change();
commit;
