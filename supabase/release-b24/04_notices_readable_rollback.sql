-- Puts back the original policy exactly as in the live structure dump (6 Dec 2026).
begin;
drop policy if exists "Anyone can read published member notices" on public.member_notices;
create policy "Anyone can read published member notices" on public.member_notices
  as permissive for select to anon, authenticated
  using (
    status = 'published'::text
    and now() < ends_at
    and exists (select 1 from business_profiles bp where bp.id = member_notices.business_profile_id and bp.status = 'approved'::text)
  );
commit;
