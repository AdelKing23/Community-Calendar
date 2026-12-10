-- READ-ONLY pre-flight for release-b24/01_combined_live_migration.sql. Changes nothing (read-only transaction, rolled back).
-- Safe to run on live only with Isaac's yes to a read-only check. Run with: psql "$LIVE_DB_URL" -f 00_live_readonly_check.sql
begin read only;
set local statement_timeout = '30s';

\echo '== 1. Fingerprints: objects the migration replaces (expected = the copy it was tested on, 5-6 Dec 2026). MISMATCH = stop and compare by hand.'
with expected(kind, name, md5) as (values
  ('fn','audit_support_update','1c755e3e9fea1e4437ec6ab0fcedf3e4'),
  ('fn','create_member_notice_notifications','a01c94c48282c3ec7cbad431710de5f5'),
  ('fn','enforce_listing_allowance','bd6491183a2e8077813d0bdb61479510'),
  ('fn','submit_event_report','500f721288a61ffb0e964517d237ce94'),
  ('fn','support_transition_listing_moderation','09e79f562c764f799b5f750e22cf93aa'),
  ('view','public_event_occurrences','7ab18d155a3d5135848cabef4781cc9d'),
  ('view','public_events','4903d7189bd28b0a743a3adcc410c557'),
  ('view','published_event_location_targets','d18445591983a7ef59fc08561919499e')),
live as (
  select 'fn' kind, proname name, md5(pg_get_functiondef(p.oid)) md5 from pg_proc p where pronamespace = 'public'::regnamespace
  union all
  select 'view', relname, md5(pg_get_viewdef(c.oid)) from pg_class c where relnamespace = 'public'::regnamespace and relkind = 'v')
select e.kind, e.name, case when l.md5 = e.md5 then 'match' when l.md5 is null then 'MISSING' else 'MISMATCH' end as status
from expected e left join live l using (kind, name) order by 1, 2;
\echo '   (a MISMATCH can also come from a different Postgres version printing the same definition differently: compare the text before deciding.)'

\echo '== 2. Already applied? (should all be false before the first run)'
select to_regclass('public.user_blocked_hosts') is not null as user_blocked_hosts_exists,
       to_regclass('public.member_notice_publish_log') is not null as notice_log_exists,
       exists (select 1 from information_schema.columns where table_schema='public' and table_name='events' and column_name='moderation_reason') as moderation_reason_exists;

\echo '== 3. Repeating listings, and whether their organisation has an active plan (lapsed ones will stop showing later dates)'
select e.id, left(e.title, 60) title, e.status, e.recurrence_interval, e.recurrence_until, bp.business_name,
       public.member_profile_has_active_subscription(e.business_profile_id) as plan_active,
       exists (select 1 from public.support_users su where su.user_id = e.submitted_by and su.is_active) as support_listed
from public.events e left join public.business_profiles bp on bp.id = e.business_profile_id
where e.recurrence_interval is not null order by e.created_at;

\echo '== 4. Listings longer than 14 days (existing rows are NOT changed; only new ones are refused)'
select id, left(title, 60) title, status, start_at, end_at, end_at - start_at as length
from public.events where listing_kind = 'event' and end_at - start_at > interval '14 days' order by start_at;

\echo '== 5. Listings over the new text limits (existing rows are NOT changed)'
select id, left(title, 40) title, char_length(title) title_len, char_length(short_description) short_len,
       char_length(long_description) long_len, char_length(venue) venue_len, contact_email, char_length(contact_phone) phone_len
from public.events
where char_length(btrim(title)) > 100 or char_length(coalesce(short_description,'')) > 280
   or char_length(coalesce(long_description,'')) > 5000 or char_length(coalesce(venue,'')) > 150
   or char_length(coalesce(contact_phone,'')) > 30
   or (nullif(btrim(coalesce(contact_email,'')),'') is not null and btrim(contact_email) !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$');

\echo '== 6. Notices over the new limits'
select id, left(title, 40) title, template_style, status, char_length(title) title_len, char_length(coalesce(summary,'')) summary_len,
       char_length(coalesce(body,'')) body_len, cardinality(image_urls) photos, hero_image_url, published_at, ends_at
from public.member_notices
where char_length(btrim(title)) > 80 or char_length(coalesce(summary,'')) > 160 or char_length(coalesce(body,'')) > 2000
   or cardinality(image_urls) > 3 or ends_at > coalesce(published_at, created_at) + interval '30 days';

\echo '== 7. Organisations that published more than 1 letter or 1 notice in the last 7 days'
select business_profile_id, case when template_style = 'weekly_letter' then 'letter' else 'notice' end kind, count(*)
from public.member_notices where published_at > now() - interval '7 days'
group by 1, 2 having count(*) > 1;

\echo '== 8. Organisations with more than 20 upcoming planning dates'
select business_profile_id, count(*) from public.events
where listing_source = 'org_calendar' and status = 'org_calendar' and end_at >= now()
group by 1 having count(*) > 20;

\echo '== 9. Counts for the record'
select (select count(*) from public.events) events, (select count(*) from public.member_notices) notices,
       (select count(*) from public.member_follows) follows, (select count(*) from public.support_requests) support_requests,
       now() as checked_at;

rollback;

-- ===== Notices readable by other people (added 10 Dec for the Home Notices feed) =====
-- If the policy text below still contains "FROM business_profiles bp" (a plain subquery), people other than the
-- organisation's owner cannot read published Notices, so release-b24/03_notices_readable_migration.sql is needed.
-- If it already says member_public_profile_is_approved(...), nothing to do.
select polname, pg_get_expr(polqual, polrelid) as using_clause
from pg_policy where polrelid = 'public.member_notices'::regclass and polname = 'Anyone can read published member notices';
