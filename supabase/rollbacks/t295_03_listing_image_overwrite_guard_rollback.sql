-- Rollback for t295_03: restore the previous (folder-only) storage policies.
begin;
alter policy "Users update own listing images" on storage.objects
  using ((bucket_id = 'listing-images'::text) and ((storage.foldername(name))[1] = (auth.uid())::text))
  with check ((bucket_id = 'listing-images'::text) and ((storage.foldername(name))[1] = (auth.uid())::text));
alter policy "Users delete own listing images" on storage.objects
  using ((bucket_id = 'listing-images'::text) and ((storage.foldername(name))[1] = (auth.uid())::text));
commit;
