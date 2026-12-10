-- Build 24 Home Notices feed (Isaac, 10 Dec 2026). STATUS: FILE ONLY. NOT APPLIED to any live database.
-- Applying it to Coast Calendar Supabase (fujngeynyosnplviyvbg) needs Isaac's separate exact yes (it joins the live yes chain).
-- Tested only on the box practice copy (stress-test/backend).
--
-- Why: the policy "Anyone can read published member notices" asks "is this organisation approved?" with a plain subquery on
-- business_profiles. That subquery runs with the READER's rights, and a reader can only see their OWN business_profiles row,
-- so for anyone except the organisation's owner (and Support) the answer is always "no" and the notice is hidden.
-- On the practice copy that means a person who Belongs with an organisation cannot read its published Notices
-- (not on the host page, and not in the new Home feed). Verify the same on live with release-b24/00_live_readonly_check.sql
-- (section "Notices readable by other people") BEFORE running this.
--
-- Fix: ask the same question through the existing SECURITY DEFINER helper public.member_public_profile_is_approved(uuid)
-- (already used by the public_member_profiles policy). Nothing else about who can read changes: still published, not expired, org approved.
-- Rollback: supabase/rollbacks/20261210120000_b24_notices_readable_by_followers_rollback.sql

begin;

drop policy if exists "Anyone can read published member notices" on public.member_notices;
create policy "Anyone can read published member notices" on public.member_notices
  as permissive for select to anon, authenticated
  using (
    status = 'published'
    and now() < ends_at
    and public.member_public_profile_is_approved(business_profile_id)
  );

commit;
