#!/bin/sh
# TASK B3 — disaster drill.  Run with:  make drill
#
# It proves that your backup works and measures your real RTO. Steps:
#  1. RPO check: find the newest backup in BACKUP_DIR; compare its age with
#     `go run ./cmd/policy rpo_hours`
#  2. take a fresh backup (sh scripts/backup.sh); count the rows of participants and users
#  3. the disaster: wipe the WHOLE database content, not just one table:
#       DROP SCHEMA public CASCADE; CREATE SCHEMA public;
#  4. note the start time, restore the newest backup (sh scripts/restore.sh <file>), note the end time
#  5. count the rows again: they must be equal to step 2
#  6. compare the elapsed seconds with `go run ./cmd/policy rto_minutes`
#  7. make a corrupted copy of the backup (for example cut it in half and copy the
#     checksum file next to it) and check that scripts/restore.sh REFUSES it; delete the copy
#  Print PASS or FAIL for each step and exit with an error if any step failed.
#  Print a short summary at the end (rows before/after, seconds vs RTO, backup age vs RPO):
#  this output goes on slide 9 and into the report appendix.
#  Helper for SQL from the shell (the same one check-backup.sh uses):
#    sql() { docker compose exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -t -A -c "$1"' sh "$1"; }
#    sql 'SELECT COUNT(*) FROM participants'
#  File age in seconds: $(date +%s) minus  stat -c %Y FILE  (Linux)  or  stat -f %m FILE  (macOS)
# Check your work with: make check-backup
set -eu
BACKUP_DIR="${BACKUP_DIR:-backups}"
FAILED=0

sql() {
  if docker compose ps -q db >/dev/null 2>&1 && [ -n "$(docker compose ps -q db 2>/dev/null)" ]; then
    docker compose exec -T db sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -t -A -c "$1"' sh "$1"
  else
    PGPASSWORD="${DB_PASSWORD:-}" psql 
      -h "${DB_HOST:-127.0.0.1}" \
      -p "${DB_PORT:-5432}" \
      -U "${DB_USER:-postgres}" \
      -d "${DB_NAME:-onprem_release}" \
      -t -A -c "$1"
  fi
}

file_mtime() {
  stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"
}

RPO_HOURS="$(go run ./cmd/policy rpo_hours)"
RTO_MINUTES="$(go run ./cmd/policy rto_minutes)"
RPO_LIMIT=$((RPO_HOURS * 3600))
RTO_LIMIT=$((RTO_MINUTES * 60))

# 1. RPO check
AGE_SEC=-1
EXISTING="$(ls -1t "${BACKUP_DIR}"/backup_*.sql.gz 2>/dev/null | head -n 1 | tr -d '\r' || true)"
if [ -n "$EXISTING" ]; then
  NOW_SEC="$(date +%s)"
  MTIME="$(file_mtime "$EXISTING")"
  AGE_SEC=$((NOW_SEC - MTIME))
  if [ "$AGE_SEC" -le "$RPO_LIMIT" ]; then
    echo "PASS  step 1: newest backup age ${AGE_SEC}s <= RPO ${RPO_LIMIT}s (${RPO_HOURS}h)"
  else
    echo "FAIL  step 1: newest backup age ${AGE_SEC}s > RPO ${RPO_LIMIT}s (${RPO_HOURS}h)"
    FAILED=1
  fi
else
  echo "FAIL  step 1: no existing backup found in ${BACKUP_DIR}"
  FAILED=1
fi

# 2. Fresh backup & row counts before disaster
sh scripts/backup.sh
NEWEST="$(ls -1t "${BACKUP_DIR}"/backup_*.sql.gz | head -n 1 | tr -d '\r')"
PART_BEFORE="$(sql 'SELECT COUNT(*) FROM participants')"
USER_BEFORE="$(sql 'SELECT COUNT(*) FROM users')"
echo "PASS  step 2: fresh backup ${NEWEST} (participants=${PART_BEFORE}, users=${USER_BEFORE})"

# 3. Disaster: wipe whole schema
sql 'DROP SCHEMA public CASCADE; CREATE SCHEMA public;' >/dev/null
echo "PASS  step 3: simulated disaster (dropped and recreated schema public)"

# 4. Restore and measure RTO
START_SEC="$(date +%s)"
sh scripts/restore.sh "$NEWEST"
END_SEC="$(date +%s)"
ELAPSED=$((END_SEC - START_SEC))
echo "PASS  step 4: restore completed in ${ELAPSED}s"

# 5. Verify row counts after restore
PART_AFTER="$(sql 'SELECT COUNT(*) FROM participants')"
USER_AFTER="$(sql 'SELECT COUNT(*) FROM users')"
if [ "$PART_AFTER" = "$PART_BEFORE" ] && [ "$USER_AFTER" = "$USER_BEFORE" ]; then
  echo "PASS  step 5: row counts match (participants=${PART_AFTER}, users=${USER_AFTER})"
else
  echo "FAIL  step 5: row counts mismatch (before=${PART_BEFORE}/${USER_BEFORE}, after=${PART_AFTER}/${USER_AFTER})"
  FAILED=1
fi

# 6. RTO check
if [ "$ELAPSED" -le "$RTO_LIMIT" ]; then
  echo "PASS  step 6: restore time ${ELAPSED}s <= RTO ${RTO_LIMIT}s (${RTO_MINUTES}m)"
else
  echo "FAIL  step 6: restore time ${ELAPSED}s > RTO ${RTO_LIMIT}s (${RTO_MINUTES}m)"
  FAILED=1
fi

# 7. Corrupted backup must be refused
CORRUPT="${BACKUP_DIR}/corrupt_drill_test.sql.gz"
head -c 100 "$NEWEST" > "$CORRUPT"
cp "${NEWEST}.sha256" "${CORRUPT}.sha256"
if sh scripts/restore.sh "$CORRUPT" >/dev/null 2>&1; then
  echo "FAIL  step 7: corrupted backup was NOT refused"
  FAILED=1
else
  echo "PASS  step 7: corrupted backup was refused"
fi
rm -f "$CORRUPT" "${CORRUPT}.sha256"

echo "--- Drill Summary ---"
echo "Rows before/after : participants ${PART_BEFORE}/${PART_AFTER}, users ${USER_BEFORE}/${USER_AFTER}"
echo "Restore time (RTO): ${ELAPSED}s vs limit ${RTO_LIMIT}s (${RTO_MINUTES}m)"
echo "Backup age (RPO)  : ${AGE_SEC}s vs limit ${RPO_LIMIT}s (${RPO_HOURS}h)"

exit "$FAILED"
