-- t302 live verification. Everything happens inside one DO block that ALWAYS ends with an exception,
-- so every change it makes is rolled back. The result summary is in the exception text (T302TEST_ROLLED_BACK {...}).
do $$
declare
  v_owner uuid := 'b64f22cb-5bf6-4e31-8901-d05815beb1b8';   -- owner of approved org e17e… (not Support)
  v_sup   uuid := '16306ba4-bd04-4869-bd6d-bbd336ba0ff5';   -- active Support user
  v_org   uuid := 'e17e7b74-8cf7-454e-8372-25a93ec9cb9d';
  v_ev uuid; v_cr uuid; v_cr2 uuid; v_rev uuid; v_path text;
  res jsonb := '{}'::jsonb; v_txt text; v_n int; v_area text;
begin
  -- Setup as postgres: borrow a published listing for the test owner, add a fake pending photo object.
  select id into v_ev from public.events where status = 'published' order by created_at limit 1;
  update public.events set submitted_by = v_owner where id = v_ev;
  v_path := v_owner || '/' || v_ev || '/pending-edits/t302-test.jpg';
  insert into storage.objects (bucket_id, name, owner) values ('listing-images', v_path, v_owner);

  -- As the owner
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';

  begin
    insert into public.event_change_requests (event_id, requested_by, change_type, proposed_changes)
    values (v_ev, v_owner, 'edit_request', jsonb_build_object('title', 'x', 'new_image', jsonb_build_object('storage_path', 'someone-else/' || v_ev || '/pending-edits/a.jpg')));
    res := res || '{"bad_photo_path_blocked": false}';
  exception when others then res := res || '{"bad_photo_path_blocked": true}';
  end;

  insert into public.event_change_requests (event_id, requested_by, change_type, proposed_changes)
  values (v_ev, v_owner, 'edit_request', jsonb_build_object('title', 'T302 edited title',
          'new_image', jsonb_build_object('storage_path', v_path, 'width', 800, 'height', 600, 'evil', 'x')))
  returning id into v_cr;
  select proposed_changes->'new_image'->>'evil' is null into strict v_txt from public.event_change_requests where id = v_cr;
  res := res || jsonb_build_object('extra_photo_keys_dropped', v_txt);
  select title into v_txt from public.events where id = v_ev;
  res := res || jsonb_build_object('live_title_unchanged_while_pending', v_txt <> 'T302 edited title');

  -- direct edit of the published listing must not be possible
  update public.events set title = 'hack' where id = v_ev;
  get diagnostics v_n = row_count;
  res := res || jsonb_build_object('owner_direct_update_rows', v_n);

  insert into public.event_change_requests (event_id, requested_by, change_type, proposed_changes)
  values (v_ev, v_owner, 'edit_request', '{"title":"T302 reject me"}') returning id into v_cr2;

  -- Anonymous public cannot see the pending photo object
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  execute 'set local role anon';
  select count(*) into v_n from storage.objects where name = v_path;
  res := res || jsonb_build_object('anon_sees_pending_photo', v_n);
  begin
    select count(*) into v_n from public.event_change_requests;
    res := res || jsonb_build_object('anon_sees_change_requests', v_n);
  exception when others then res := res || '{"anon_sees_change_requests": "denied"}';
  end;

  -- As Support: apply one, reject the other
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', v_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.support_apply_event_change_request(v_cr, 'approved_applied', 'Looks good');
  update public.event_change_requests set status = 'rejected', review_reason = 'other', support_note = 'Not suitable', reviewed_at = now() where id = v_cr2;

  execute 'reset role';
  select title into v_txt from public.events where id = v_ev;
  res := res || jsonb_build_object('title_after_apply', v_txt);
  select count(*) into v_n from public.event_images where event_id = v_ev and storage_path = v_path;
  res := res || jsonb_build_object('photo_swapped_in', v_n = 1);
  select string_agg(title || ' | ' || body, ' || ' order by created_at) into v_txt from public.user_notifications
   where user_id = v_owner and related_id = v_ev and created_at >= now();
  res := res || jsonb_build_object('owner_notifications', v_txt);

  -- Published notice lock (as owner)
  -- (no notices exist live; skip creating one because it needs an active subscription)

  -- ORG: owner edits a public field of the approved organisation
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  update public.business_profiles set about = 'T302 pending about text' where id = v_org;
  execute 'reset role';
  select about into v_txt from public.business_profiles where id = v_org;
  res := res || jsonb_build_object('org_about_live_unchanged', v_txt is distinct from 'T302 pending about text');
  select id, proposed->'business'->>'about' into v_rev, v_txt from public.org_profile_revisions where business_profile_id = v_org and status = 'pending';
  res := res || jsonb_build_object('org_revision_holds_about', v_txt);
  select count(*) into v_n from public.user_notifications where user_id = v_sup and title = 'Organisation changes to review' and related_id = v_org and created_at >= now();
  res := res || jsonb_build_object('support_alerted', v_n);

  -- Public profile part: create a published page for the org (as postgres), then the owner saves via the app RPC.
  select slug into v_area from public.location_scopes where is_public and is_selectable order by slug limit 1;
  insert into public.public_member_profiles (id, public_slug, display_name, area_scope_id, published_at, public_contact_revision, public_contact_confirmed_revision)
  values (v_org, 't302-test-page', 'Old Page Name', v_area, now(), gen_random_uuid(), null);
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    perform public.save_member_public_profile_with_images(v_org, 'New Page Name', v_area, 'New bio', null, 'public@example.com');
    res := res || '{"owner_page_save": "ok"}';
  exception when others then res := res || jsonb_build_object('owner_page_save', sqlerrm);
  end;
  select count(*) into v_n from public.org_profile_revisions;   -- owner can read own revisions
  res := res || jsonb_build_object('owner_can_read_own_revisions', v_n);
  execute 'reset role';
  select display_name || ' / published=' || (published_at is not null) into v_txt from public.public_member_profiles where id = v_org;
  res := res || jsonb_build_object('live_page_while_pending', v_txt);

  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  execute 'set local role anon';
  begin
    select count(*) into v_n from public.org_profile_revisions;
    res := res || jsonb_build_object('anon_reads_revisions', v_n);
  exception when others then res := res || '{"anon_reads_revisions": "denied"}';
  end;
  select string_agg(display_name, ',') into v_txt from public.public_host_directory where id = v_org;
  res := res || jsonb_build_object('public_directory_shows', v_txt);
  execute 'reset role';

  -- Support approves
  perform set_config('request.jwt.claims', json_build_object('sub', v_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.support_review_org_profile_revision(v_rev, true, null);
  execute 'reset role';
  select bp.about || ' / ' || pm.display_name || ' / ' || coalesce(pm.public_contact_email, '-') || ' / confirmed=' || (pm.public_contact_confirmed_revision = pm.public_contact_revision)
    into v_txt from public.business_profiles bp join public.public_member_profiles pm on pm.id = bp.id where bp.id = v_org;
  res := res || jsonb_build_object('after_approval', v_txt);
  select string_agg(title, ',') into v_txt from public.user_notifications where user_id = v_owner and related_id = v_org and created_at >= now();
  res := res || jsonb_build_object('owner_org_notifications', v_txt);

  -- Reject path: new edit then reject
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  update public.business_profiles set business_name = 'Adult Stuff Ltd' where id = v_org;
  execute 'reset role';
  select id into v_rev from public.org_profile_revisions where business_profile_id = v_org and status = 'pending';
  perform set_config('request.jwt.claims', json_build_object('sub', v_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    perform public.support_review_org_profile_revision(v_rev, false, null);
    res := res || '{"reject_without_reason_blocked": false}';
  exception when others then res := res || '{"reject_without_reason_blocked": true}';
  end;
  perform public.support_review_org_profile_revision(v_rev, false, 'Name does not match the organisation');
  execute 'reset role';
  select business_name <> 'Adult Stuff Ltd' into strict v_txt from public.business_profiles where id = v_org;
  res := res || jsonb_build_object('rejected_name_not_live', v_txt);

  raise exception 'T302TEST_ROLLED_BACK %', res;
end $$;
