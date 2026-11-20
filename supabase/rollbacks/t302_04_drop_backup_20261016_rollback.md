# Rollback for t302_04 (restore the 16 Oct copy)

Only if the old copy is ever needed again. It recreates schema `backup_20261016` with all 29 tables and rows;
it does not touch live tables.

Run on the Mac (Isaac types his own database password; Session pooler string):

    /opt/homebrew/opt/libpq/bin/psql "SESSION-POOLER-STRING" -v ON_ERROR_STOP=1 \
      -f ~/Projects/CoastCalendar-backups/t295/backup_20261016_full.sql

Check: md5 of the file should be c637a239af2815b5a16b4d04deb53aa4 before restoring.
