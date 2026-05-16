#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "ERROR: .env not found at $ENV_FILE" >&2
  exit 1
fi

set -a
# shellcheck source=.env
source "$ENV_FILE"
set +a

: "${DB_HOST:?DB_HOST not set}"
: "${DB_PORT:?DB_PORT not set}"
: "${DB_USER:?DB_USER not set}"
: "${BACKUP_DIR:?BACKUP_DIR not set}"
EXCLUDE_DBS="${EXCLUDE_DBS:-postgres template0 template1}"
EXCLUDE_PATTERN="${EXCLUDE_PATTERN:-}"

export PGPASSWORD="${DB_PASSWORD:-}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
TARGET_DIR="$BACKUP_DIR/$TIMESTAMP"
mkdir -p "$TARGET_DIR"

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Connecting to $DB_HOST:$DB_PORT as $DB_USER"
echo "[$(date '+%Y-%m-%d %H:%M:%S')] Backup target: $TARGET_DIR"

mapfile -t DATABASES < <(
  psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d postgres --no-password \
    -tAc "SELECT datname FROM pg_database WHERE datistemplate = false ORDER BY datname"
)

SUCCESS=0
FAILED=0
SKIPPED=0

for DB in "${DATABASES[@]}"; do
  [[ -z "$DB" ]] && continue

  # skip system/excluded DBs
  if echo " $EXCLUDE_DBS " | grep -qw " $DB "; then
    echo "  SKIP  $DB (excluded)"
    (( SKIPPED++ )) || true
    continue
  fi

  # skip pattern-matched DBs (e.g. prisma shadow DBs)
  if [[ -n "$EXCLUDE_PATTERN" && "$DB" == *"$EXCLUDE_PATTERN"* ]]; then
    echo "  SKIP  $DB (matches exclude pattern)"
    (( SKIPPED++ )) || true
    continue
  fi

  OUT="$TARGET_DIR/$DB.sql.gz"
  echo -n "  DUMP  $DB ... "

  if pg_dump -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" --no-password -Fp "$DB" \
      | gzip -9 > "$OUT"; then
    SIZE="$(du -sh "$OUT" | cut -f1)"
    echo "done ($SIZE)"
    (( SUCCESS++ )) || true
  else
    echo "FAILED"
    rm -f "$OUT"
    (( FAILED++ )) || true
  fi
done

echo ""
echo "[$(date '+%Y-%m-%d %H:%M:%S')] Summary: $SUCCESS dumped, $FAILED failed, $SKIPPED skipped"
echo "[$(date '+%Y-%m-%d %H:%M:%S')] Output:  $TARGET_DIR"

if (( FAILED > 0 )); then
  exit 1
fi
