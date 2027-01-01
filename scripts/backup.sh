#!/bin/sh
# TASK B1 — take a backup of the database.  Run with:  make backup
#
# Steps, in this order:
#  1. create the backup folder (BACKUP_DIR, default "backups") with permission 700
#  Tip: put `umask 077` near the top, then every file the script creates is owner-only.
#  2. dump the database:   docker compose exec -T db sh -c 'pg_dump ...' | gzip > <file>
#     file name: backup_YYYYmmdd_HHMMSS.sql.gz
#     use --clean --if-exists --no-owner --no-privileges so a restore replaces the tables
#     and also works on another machine
#  3. make sure the file is a valid, non-empty dump (gzip -t, and it contains "CREATE TABLE");
#     a failed pg_dump still leaves a tiny valid .gz, so a bare exit code is not enough
#     (tip: dump to <file>.part first and rename it only after the check passes)
#  4. write the SHA-256 checksum next to it: <file>.sha256  in the format "<hex>  <file name>"
#     (sha256sum on Linux, shasum -a 256 on macOS)
#  5. set permission 600 on the backup and on the checksum file
#  6. keep only the newest N backups, N = `go run ./cmd/policy retention_count`
# Check your work with: make check-backup
set -eu
umask 077

BACKUP_DIR="${BACKUP_DIR:-backups}"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

STAMP="$(date +%Y%m%d_%H%M%S)"
FILENAME="backup_${STAMP}.sql.gz"
OUT_FILE="${BACKUP_DIR}/${FILENAME}"
TMP_FILE="${OUT_FILE}.part"

cleanup() {
  rm -f "$TMP_FILE"
}
trap cleanup EXIT

if docker compose ps -q db >/dev/null 2>&1 && [ -n "$(docker compose ps -q db 2>/dev/null)" ]; then
  docker compose exec -T db sh -c \
    'PGPASSWORD="$POSTGRES_PASSWORD" pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner --no-privileges' \
    | gzip > "$TMP_FILE"
else
  PGPASSWORD="${DB_PASSWORD:-}" pg_dump \
    -h "${DB_HOST:-127.0.0.1}" \
    -p "${DB_PORT:-5432}" \
    -U "${DB_USER:-postgres}" \
    -d "${DB_NAME:-onprem_release}" \
    --clean --if-exists --no-owner --no-privileges \
    | gzip > "$TMP_FILE"
fi

gzip -dc "$TMP_FILE" >/dev/null
if ! gzip -dc "$TMP_FILE" | grep -q "CREATE TABLE"; then
  echo "backup failed: dump does not contain CREATE TABLE" >&2
  exit 1
fi

mv "$TMP_FILE" "$OUT_FILE"

if command -v sha256sum >/dev/null 2>&1; then
  HEX="$(sha256sum "$OUT_FILE" | awk '{print $1}')"
else
  HEX="$(shasum -a 256 "$OUT_FILE" | awk '{print $1}')"
fi
printf '%s  %s\n' "$HEX" "$FILENAME" > "${OUT_FILE}.sha256"

chmod 600 "$OUT_FILE" "${OUT_FILE}.sha256"

N="$(go run ./cmd/policy retention_count)"
COUNT=0
for f in $(ls -1t "${BACKUP_DIR}"/backup_*.sql.gz 2>/dev/null); do
  COUNT=$((COUNT + 1))
  if [ "$COUNT" -gt "$N" ]; then
    rm -f "$f" "${f}.sha256"
  fi
done

echo "backup created: ${OUT_FILE}"
