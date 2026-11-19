-- PREPARED ONLY (t295). NOT applied to live. Needs Isaac's OK before anyone runs it.
-- Project: fujngeynyosnplviyvbg. Run in the Supabase SQL editor as one script; it is wrapped in a transaction.
-- Audit M3: a listing photo could be replaced or deleted after Support approved the listing, because the storage
-- UPDATE/DELETE policies only checked "the file is in your folder". Uploads were already limited to listings that are
-- still editable; this gives replace/delete the same rule (matching the event_images table policies).

begin;

alter policy "Users update own listing images" on storage.objects
  using (
    bucket_id = 'listing-images'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.events e
      where e.id::text = lower((storage.foldername(objects.name))[2])
        and e.submitted_by = auth.uid()
        and e.status = any (array['pending_review'::listing_status, 'org_calendar'::listing_status])
    )
  )
  with check (
    bucket_id = 'listing-images'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.events e
      where e.id::text = lower((storage.foldername(objects.name))[2])
        and e.submitted_by = auth.uid()
        and e.status = any (array['pending_review'::listing_status, 'org_calendar'::listing_status])
    )
  );

alter policy "Users delete own listing images" on storage.objects
  using (
    bucket_id = 'listing-images'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.events e
      where e.id::text = lower((storage.foldername(objects.name))[2])
        and e.submitted_by = auth.uid()
        and e.status = any (array['pending_review'::listing_status, 'approved_awaiting_payment'::listing_status,
                                  'rejected'::listing_status, 'archived'::listing_status, 'org_calendar'::listing_status])
    )
  );

commit;
-- Account deletion (service role) and Support are not affected by these policies.
