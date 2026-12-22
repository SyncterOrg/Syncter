#!/usr/bin/env bash
# =============================================================================
# Syncter self-host backup.
#
# Stops the app, copies the SQLite database (with the -wal or -journal file that
# an unclean stop leaves behind) and the files people shared, writes checksums,
# then restarts the app. The backup directory is created with mode 0700 and files
# with 0600.
#
# It does not copy .env. Keep DATA_ENCRYPTION_KEY and JWT_SECRET somewhere else:
# a restored server needs the same ones.
#
# Usage:
#   ./backup.sh [--keep-stopped]
#
#   --keep-stopped  Do not restart the container afterwards.
#
# Environment overrides:
#   COMPOSE_FILE, ENV_FILE, SYNCTER_SERVICE, BACKUP_ROOT,
#   DB_PATH_IN_CONTAINER, SHARE_DIR_IN_CONTAINER
#
# This script never deletes old backups and never removes the data volume.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
COMPOSE_FILE="${COMPOSE_FILE:-$SCRIPT_DIR/docker-compose.yml}"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/.env}"
SERVICE="${SYNCTER_SERVICE:-syncter}"
BACKUP_ROOT="${BACKUP_ROOT:-$SCRIPT_DIR/backups}"
DB_PATH_IN_CONTAINER="${DB_PATH_IN_CONTAINER:-/data/sync.db}"

KEEP_STOPPED=0
WAS_RUNNING=0
STAGING=""
DEST=""
CID=""

log()  { printf '[backup] %s\n' "$*" >&2; }
warn() { printf '[backup] WARNING: %s\n' "$*" >&2; }
die()  { printf '[backup] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Syncter self-host backup.

Usage:
  ./backup.sh [--keep-stopped]

  --keep-stopped  Do not restart the container afterwards.

Environment overrides:
  COMPOSE_FILE, ENV_FILE, SYNCTER_SERVICE, BACKUP_ROOT,
  DB_PATH_IN_CONTAINER, SHARE_DIR_IN_CONTAINER
EOF
}

for arg in "$@"; do
  case "$arg" in
    --keep-stopped) KEEP_STOPPED=1 ;;
    -h|--help)      usage; exit 0 ;;
    *)              die "unknown argument: $arg (try --help)" ;;
  esac
done

command -v docker >/dev/null 2>&1 || die "docker is required"
[ -f "$COMPOSE_FILE" ] || die "compose file not found: $COMPOSE_FILE"
[ -f "$ENV_FILE" ]     || die "env file not found: $ENV_FILE (cp .env.example .env and edit it)"

if grep -Eq "^[[:space:]]*DATABASE_URL=[\"']?postgres" "$ENV_FILE"; then
  die "this server uses PostgreSQL (DATABASE_URL in $ENV_FILE); back it up with pg_dump and copy its shared files yourself"
fi

# The server resolves a relative SHARE_STORAGE_DIR from /data.
SHARE_DIR_IN_CONTAINER="${SHARE_DIR_IN_CONTAINER:-$(sed -n 's/^SHARE_STORAGE_DIR=//p' "$ENV_FILE" | tail -n 1 | tr -d "\"'")}"
case "${SHARE_DIR_IN_CONTAINER:=share-data}" in
  /*) ;;
  *)  SHARE_DIR_IN_CONTAINER="/data/$SHARE_DIR_IN_CONTAINER" ;;
esac

if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
  die "sha256sum or shasum is required"
fi

compose() {
  docker compose --project-directory "$SCRIPT_DIR" --env-file "$ENV_FILE" -f "$COMPOSE_FILE" "$@"
}

compose version >/dev/null 2>&1 || die "docker compose v2 is required"

CID="$(compose ps -a -q "$SERVICE" 2>/dev/null | head -n 1 || true)"
[ -n "$CID" ] || die "container for service '$SERVICE' not found; start it once with docker compose up -d"

restart_app() {
  if [ "$WAS_RUNNING" -eq 1 ] && [ "$KEEP_STOPPED" -eq 0 ]; then
    log "Restarting $SERVICE"
    compose start "$SERVICE" >/dev/null 2>&1 || log "WARNING: failed to restart $SERVICE; start it manually"
  elif [ "$WAS_RUNNING" -eq 1 ] && [ "$KEEP_STOPPED" -eq 1 ]; then
    log "$SERVICE left stopped (--keep-stopped)"
  fi
}

cleanup() {
  if [ -n "${STAGING:-}" ] && [ -d "$STAGING" ]; then
    case "$STAGING" in
      "$BACKUP_ROOT"/.tmp.*) rm -rf -- "$STAGING" ;;
      *) log "WARNING: refusing to remove unexpected staging path: $STAGING" ;;
    esac
  fi
  restart_app
}
trap cleanup EXIT

if compose ps --status running --services 2>/dev/null | grep -qx "$SERVICE"; then
  WAS_RUNNING=1
  log "Stopping $SERVICE for a consistent SQLite copy"
  compose stop "$SERVICE" >/dev/null
else
  log "$SERVICE is not running; copying the stopped container"
fi

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$BACKUP_ROOT"
chmod 700 "$BACKUP_ROOT"
STAGING="$(mktemp -d "$BACKUP_ROOT/.tmp.XXXXXX")"
chmod 700 "$STAGING"

log "Copying database from $DB_PATH_IN_CONTAINER"
docker cp "$CID:$DB_PATH_IN_CONTAINER" "$STAGING/sync.db" >/dev/null \
  || die "failed to copy database (is the app initialized?)"

# Copies a path that may be missing. Any other failure stops the backup, so that
# an incomplete one is never kept.
copy_if_present() {
  local message
  if message="$(docker cp "$CID:$1" "$2" 2>&1 >/dev/null)"; then
    return 0
  fi
  if printf '%s' "$message" | grep -Eiq 'could not find|no such'; then
    return 1
  fi
  die "failed to copy $1: $message"
}

# A server that stopped cleanly leaves neither file. After an unclean stop the
# database is complete only together with them. SQLite makes -shm again by itself.
for suffix in -wal -journal; do
  if copy_if_present "${DB_PATH_IN_CONTAINER}${suffix}" "$STAGING/sync.db${suffix}"; then
    log "Copied SQLite sidecar ${suffix}"
  fi
done

# The folder appears with the first share.
mkdir "$STAGING/share-data"
if copy_if_present "$SHARE_DIR_IN_CONTAINER/." "$STAGING/share-data"; then
  log "Copied shared files from $SHARE_DIR_IN_CONTAINER"
else
  log "No shared files in $SHARE_DIR_IN_CONTAINER"
fi

db_size="$(wc -c < "$STAGING/sync.db" | tr -d ' ')"
[ "$db_size" -gt 0 ] || die "copied database is empty"
db_header="$(head -c 15 "$STAGING/sync.db" 2>/dev/null || true)"
[ "$db_header" = "SQLite format 3" ] || die "copied database does not look like SQLite"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$@"
  else
    shasum -a 256 "$@"
  fi
}

(
  cd "$STAGING"
  : > SHA256SUMS
  for f in sync.db sync.db-wal sync.db-journal share-data/*; do
    if [ -f "$f" ]; then
      sha256 "$f" >> SHA256SUMS
    fi
  done
)

share_count="$(find "$STAGING/share-data" -type f | wc -l | tr -d ' ')"

{
  printf 'created_at=%s\n' "$timestamp"
  printf 'service=%s\n' "$SERVICE"
  printf 'database=%s\n' "$DB_PATH_IN_CONTAINER"
  printf 'db_size=%s\n' "$db_size"
  printf 'shared_files=%s\n' "$share_count"
  printf 'compose_file=%s\n' "$COMPOSE_FILE"
} > "$STAGING/manifest.txt"

find "$STAGING" -type d -exec chmod 700 {} +
find "$STAGING" -type f -exec chmod 600 {} +

DEST="$BACKUP_ROOT/$timestamp"
if [ -e "$DEST" ]; then
  DEST="$DEST-$$"
fi
mv -- "$STAGING" "$DEST"
STAGING=""

log "Backup complete: $DEST"
log "  sync.db: $db_size bytes, shared files: $share_count"
log "  checksums: $DEST/SHA256SUMS"
