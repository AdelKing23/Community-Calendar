-- t302_05 check, run live 20 Nov 2026. Always ends with an exception, so nothing is kept.
-- Result: candidates=[t302a.jpg=pending-edit photo no longer used] authenticated_exec=blocked
--   a: 10-day-old unused pending-edit photo        -> eligible
--   b: same, but its path appears in a NEW table   -> kept (any column anywhere protects)
--   c: used by a pending edit request              -> kept
--   d: only 3 days old                             -> kept (grace)
--   e: 10 days old but not edit-related            -> kept (out of scope)
do $$
declare e record; p text; res text; anon_ok text := 'blocked';
begin
  select id, submitted_by into e from public.events where status='published' and submitted_by is not null limit 1;
  p := lower(e.submitted_by::text) || '/' || lower(e.id::text) || '/pending-edits/';
  insert into storage.objects (bucket_id, name, created_at, updated_at) values
    ('listing-images', p||'t302a.jpg', now()-interval '10 days', now()-interval '10 days'),
    ('listing-images', p||'t302b.jpg', now()-interval '10 days', now()-interval '10 days'),
    ('listing-images', p||'t302c.jpg', now()-interval '10 days', now()-interval '10 days'),
    ('listing-images', p||'t302d.jpg', now()-interval '3 days', now()-interval '3 days'),
    ('listing-images', lower(e.submitted_by::text)||'/'||lower(e.id::text)||'/t302e.jpg', now()-interval '10 days', now()-interval '10 days');
  create table public.zz_t302_cleanup_test (ref text);
  insert into public.zz_t302_cleanup_test values ('https://x/storage/v1/object/sign/listing-images/'||p||'t302b.jpg?token=1');
  insert into public.event_change_requests (event_id, requested_by, change_type, status, proposed_changes) values (e.id, e.submitted_by, 'edit_request', 'pending', jsonb_build_object('title','x','new_image', jsonb_build_object('storage_path', p||'t302c.jpg')));
  select string_agg(split_part(object_name,'/',4)||'='||reason, '; ') into res from public.storage_orphan_candidates(interval '7 days');
  begin
    set local role authenticated;
    perform public.storage_orphan_candidates();
    anon_ok := 'ALLOWED(bad)';
  exception when insufficient_privilege then anon_ok := 'blocked';
  end;
  reset role;
  raise exception 'T302TEST_ROLLED_BACK candidates=[%] authenticated_exec=%', coalesce(res,'none'), anon_ok;
end $$;
