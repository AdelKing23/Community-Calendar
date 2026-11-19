-- Rollback for t295_04: remove the Support heads-up triggers and function (audit rows already written are kept).
begin;
drop trigger if exists zz_alert_support_public_detail_change on public.business_profiles;
drop trigger if exists zz_alert_support_public_detail_change on public.public_member_profiles;
drop function if exists public.alert_support_on_public_detail_change();
commit;
