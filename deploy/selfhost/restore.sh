#!/usr/bin/env bash
# =============================================================================
# Syncter self-host restore.
#
# Restores a directory produced by backup.sh into the running compose stack.
# The app is stopped first, files are copied into the /data volume, ownership is
# repaired to uid/gid 10001, and the app is started again.
#
# Usage:
#   ./restore.sh <backup-dir> [--yes] [--no-start]
#
#   --yes        Required for non-interactive use. Without it you must type
#                RESTORE at the confirmation prompt.
#   --no-start   Copy files but leave the container stopped for inspection.
#
# This script never deletes a backup or the data volume. It overwrites
# /data/sync.db; that is the point of a restore, hence the explicit confirmation.
# =============================================================================
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
COMPOSE_FILE="${COMPOSE_FILE:-$SCRIPT_DIR/docker-compose.yml}"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/.env}"
SERVICE="${SYNCTER_SERVICE:-syncter}"

BACKUP_DIR=""
ASSUME_YES=0
NO_START=0
CID=""

log()  { printf '[restore] %s\n' "$*" >&2; }
warn() { printf '[restore] WARNING: %s\n' "$*" >&2; }
die()  { printf '[restore] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Syncter self-host restore.

Usage:
  ./restore.sh <backup-dir> [--yes] [--no-start]

  --yes        Required for non-interactive use. Without it you must type
               RESTORE at the confirmation prompt.
  --no-start   Copy files but leave the container stopped for inspection.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --yes)      ASSUME_YES=1 ;;
    --no-start) NO_START=1 ;;
    -h|--help)  usage; exit 0 ;;
    -*)         die "unknown argument: $1 (try --help)" ;;
    *)
      [ -z "$BACKUP_DIR" ] || die "only one backup directory may be supplied"
      BACKUP_DIR="$1"
      ;;
  esac
  shift
done

[ -n "$BACKUP_DIR" ] || { usage; exit 2; }
[ -d "$BACKUP_DIR" ] || die "backup directory not found: $BACKUP_DIR"
BACKUP_DIR="$(cd -- "$BACKUP_DIR" >/dev/null 2>&1 && pwd)"

command -v docker >/dev/null 2>&1 || die "docker is required"
[ -f "$COMPOSE_FILE" ] || die "compose file not found: $COMPOSE_FILE"
[ -f "$ENV_FILE" ]     || die "env file not found: $ENV_FILE"

compose() {
  docker compose --project-directory "$SCRIPT_DIR" --env-file "$ENV_FILE" -f "$COMPOSE_FILE" "$@"
}
compose version >/dev/null 2>&1 || die "docker compose v2 is required"

DB_SRC="$BACKUP_DIR/sync.db"

[ -f "$DB_SRC" ] || die "missing $DB_SRC"
db_size="$(wc -c < "$DB_SRC" | tr -d ' ')"
[ "$db_size" -gt 0 ] || die "backup database is empty"
db_header="$(head -c 15 "$DB_SRC" 2>/dev/null || true)"
[ "$db_header" = "SQLite format 3" ] || die "backup database does not look like SQLite"

# Verify before touching the running service.
if [ -f "$BACKUP_DIR/SHA256SUMS" ]; then
  log "Verifying SHA256SUMS"
  if command -v sha256sum >/dev/null 2>&1; then
    ( cd "$BACKUP_DIR" && sha256sum -c SHA256SUMS ) >&2
  elif command -v shasum >/dev/null 2>&1; then
    ( cd "$BACKUP_DIR" && shasum -a 256 -c SHA256SUMS ) >&2
  else
    die "sha256sum or shasum is required to verify this backup"
  fi
else
  warn "no SHA256SUMS in backup; only size/header checks are available"
fi

if [ "$ASSUME_YES" -ne 1 ]; then
  [ -t 0 ] || die "refusing a non-interactive restore without --yes"
  printf '[restore] This overwrites /data/sync.db for service %s.\n' "$SERVICE"
  printf '[restore] Type RESTORE to continue: '
  answer=""
  read -r answer
  [ "$answer" = "RESTORE" ] || die "aborted"
fi

CID="$(compose ps -a -q "$SERVICE" 2>/dev/null | head -n 1 || true)"
if [ -z "$CID" ]; then
  log "Container not found; creating it from the current compose config"
  compose create "$SERVICE" >/dev/null
  CID="$(compose ps -a -q "$SERVICE" 2>/dev/null | head -n 1 || true)"
  [ -n "$CID" ] || die "failed to create a container for service $SERVICE"
fi

if compose ps --status running --services 2>/dev/null | grep -qx "$SERVICE"; then
  log "Stopping $SERVICE"
  compose stop "$SERVICE" >/dev/null
fi

log "Restoring database ($db_size bytes)"
docker cp "$DB_SRC" "$CID:/data/sync.db" >/dev/null

for suffix in -wal -shm; do
  if [ -f "$BACKUP_DIR/sync.db${suffix}" ]; then
    docker cp "$BACKUP_DIR/sync.db${suffix}" "$CID:/data/sync.db${suffix}" >/dev/null
    log "Restored SQLite sidecar ${suffix}"
  fi
done

# The app runs as 10001. docker cp may write files as root; a one-off root
# helper on the same volume fixes ownership and removes stale WAL sidecars when
# the backup did not include them. The app container itself stays non-root.
log "Repairing /data ownership and SQLite sidecars"
compose run --rm --no-deps --user 0 \
  --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER \
  --entrypoint /bin/sh "$SERVICE" -c '
  set -eu
  if [ ! -f /data/sync.db-wal ]; then
    rm -f /data/sync.db-wal /data/sync.db-shm
  fi
  chown 10001:10001 /data /data/sync.db
  chmod 700 /data
  chmod 600 /data/sync.db
  for f in /data/sync.db-wal /data/sync.db-shm; do
    if [ -f "$f" ]; then
      chown 10001:10001 "$f"
      chmod 600 "$f"
    fi
  done
' >/dev/null

if [ "$NO_START" -eq 1 ]; then
  log "Files restored; container left stopped (--no-start)"
else
  log "Starting $SERVICE"
  compose start "$SERVICE" >/dev/null
  log "Restore complete. Check: docker compose ps && curl -fsS http://127.0.0.1:8080/api/v1/health (or your SYNCTER_HTTP_PORT)"
fi
