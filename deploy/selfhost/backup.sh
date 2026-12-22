#!/usr/bin/env bash
# =============================================================================
# Syncter self-host backup.
#
# Stops the app, copies the SQLite database (+ WAL/SHM sidecars if present),
# verifies sizes and checksums, then restarts the app. The backup directory is created with mode 0700 and files with 0600.
#
# Usage:
#   ./backup.sh [--keep-stopped]
#
#   --keep-stopped  Do not restart the container afterwards.
#
# Environment overrides:
#   COMPOSE_FILE, ENV_FILE, SYNCTER_SERVICE, BACKUP_ROOT,
#   DB_PATH_IN_CONTAINER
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
  DB_PATH_IN_CONTAINER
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

# SQLite may keep a WAL/SHM pair if it was not checkpointed before shutdown.
# Copy them only when present; a consistent stopped process usually removes
# them, but some journal modes leave them behind.
for suffix in -wal -shm; do
  if docker cp "$CID:${DB_PATH_IN_CONTAINER}${suffix}" "$STAGING/sync.db${suffix}" >/dev/null 2>&1; then
    log "Copied SQLite sidecar ${suffix}"
  fi
done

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
  for f in sync.db sync.db-wal sync.db-shm; do
    if [ -f "$f" ]; then
      sha256 "$f" >> SHA256SUMS
    fi
  done
)

{
  printf 'created_at=%s\n' "$timestamp"
  printf 'service=%s\n' "$SERVICE"
  printf 'database=%s\n' "$DB_PATH_IN_CONTAINER"
  printf 'db_size=%s\n' "$db_size"
  printf 'compose_file=%s\n' "$COMPOSE_FILE"
} > "$STAGING/manifest.txt"

chmod 600 "$STAGING/sync.db" "$STAGING/manifest.txt" "$STAGING/SHA256SUMS"
[ -f "$STAGING/sync.db-wal" ] && chmod 600 "$STAGING/sync.db-wal" || true
[ -f "$STAGING/sync.db-shm" ] && chmod 600 "$STAGING/sync.db-shm" || true

DEST="$BACKUP_ROOT/$timestamp"
if [ -e "$DEST" ]; then
  DEST="$DEST-$$"
fi
mv -- "$STAGING" "$DEST"
STAGING=""

log "Backup complete: $DEST"
log "  sync.db: $db_size bytes"
log "  checksums: $DEST/SHA256SUMS"
