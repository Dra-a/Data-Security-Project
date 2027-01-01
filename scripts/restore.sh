#!/bin/sh
# TASK B2 — restore a backup.  Run with:  make restore FILE=backups/backup_XXXX.sql.gz
#
# Steps:
#  1. check that FILE was given and exists, and that FILE.sha256 exists
#  2. REFUSE a file that is not intact: compute the SHA-256 of FILE itself and compare
#     it with the first field of FILE.sha256; also check gzip -t. Exit with an error
#     BEFORE touching the database if anything is wrong.
#  3. load the dump:   gunzip -c FILE | docker compose exec -T db sh -c 'psql ... -v ON_ERROR_STOP=1 --single-transaction'
#     --single-transaction: if one statement fails, nothing is changed (all or nothing)
set -eu
FILE="${1:-}"

if [ -z "$FILE" ]; then
  echo "usage: $0 <backup-file.sql.gz>" >&2
  exit 1
fi

if [ ! -f "$FILE" ]; then
  echo "restore failed: backup file not found: $FILE" >&2
  exit 1
fi

SHA_FILE="${FILE}.sha256"
if [ ! -f "$SHA_FILE" ]; then
  echo "restore failed: checksum file not found: $SHA_FILE" >&2
  exit 1
fi

EXPECTED="$(awk '{print $1}' "$SHA_FILE")"
if command -v sha256sum >/dev/null 2>&1; then
  ACTUAL="$(sha256sum "$FILE" | awk '{print $1}')"
else
  ACTUAL="$(shasum -a 256 "$FILE" | awk '{print $1}')"
fi

if [ -z "$EXPECTED" ] || [ "$ACTUAL" != "$EXPECTED" ]; then
  echo "restore refused: checksum mismatch for $FILE" >&2
  exit 1
fi

if ! gzip -t "$FILE"L; then
  echo "restore refused: corrupted gzip file $FILE" >&2
  exit 1
fi

if docker compose ps -q db >/dev/null 2>&1 && [ -n "$(docker compose ps -q db 2>/dev/null)" ]; then
  gunzip -c "$FILE" | docker compose exec -T db sh -c \
    'PGPASSWORD="$POSTGRES_PASSWORD" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1 --single-transaction'
else
  gunzip -c "$FILE" | PGPASSWORD="${DB_PASSWORD:-}" psql \
    -h "${DB_HOST:-127.0.0.1}" \
    -p "${DB_PORT:-5432}" \
    -U "${DB_USER:-postgres}" \
    -d "${DB_NAME:-onprem_release}" \
    -v ON_ERROR_STOP=1 \
    --single-transaction
fi

echo "restore complete: $FILE"
