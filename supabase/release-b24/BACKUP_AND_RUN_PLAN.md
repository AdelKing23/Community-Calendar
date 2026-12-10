# Build 24 live database change: backup, check, run, undo (FILE ONLY, nothing run live)

Project: Coast Calendar Supabase `fujngeynyosnplviyvbg`. Each step that touches live needs Isaac's own yes.

1. **Backup (yes #1).** Supabase dashboard > Database > Backups: note the latest daily backup time (NZDT). Also take a schema+data dump:
   `pg_dump "$LIVE_DB_URL" -n public -Fc -f cc-live-pre-b24-$(date +%Y%m%d-%H%M).dump` and keep it off the box too.
2. **Read-only check (yes #2, can be the same yes as 1).** `psql "$LIVE_DB_URL" -f 00_live_readonly_check.sql`.
   Stop if section 1 shows MISSING/MISMATCH (compare the text first), or section 2 shows any `t`.
   Sections 3-8 list existing rows the new rules would have refused; they are NOT changed, only new ones are refused. Lapsed-plan repeats stop showing later dates.
3. **Run (yes #3).** `psql "$LIVE_DB_URL" -v ON_ERROR_STOP=1 -f 01_combined_live_migration.sql` (one transaction: all or nothing). Re-running is safe.
4. **Smoke test:** open the app signed out (Home loads), block/unblock an org, Belong/Leave, Support takedown with a reason.
5. **Undo if needed (separate yes):** `psql "$LIVE_DB_URL" -v ON_ERROR_STOP=1 -f 02_combined_rollback.sql`. Warning: deletes the account copy of people's blocks.

Rehearsed on the box practice copy (blocked-hosts table removed to match live): apply OK, re-apply OK, rollback OK, Home view count back to the pre-change number.
