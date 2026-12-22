#!/usr/bin/env bash
# =============================================================================
# Syncter self-host smoke test.
#
#   ./smoke.sh
#   SYNCTER_URL=https://sync.example.com ./smoke.sh
#
# Requires curl and jq. It checks the running server and creates no account:
#   1. waits for GET /api/v1/health,
#   2. asks POST /api/v1/accounts/kdf for an address (answers the same for any address),
#   3. refuses a sign-in to an account that does not exist,
#   4. checks that removed password and sync routes answer 404.
#
# It sends no credentials and writes nothing to the server.
# =============================================================================
set -euo pipefail
umask 077

BASE_URL="${SYNCTER_URL:-${BASE_URL:-http://127.0.0.1:8080}}"
BASE_URL="${BASE_URL%/}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-60}"

log()  { printf '[smoke] %s\n' "$*"; }
die()  { printf '[smoke] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
Syncter self-host smoke test.

Usage:
  ./smoke.sh
  SYNCTER_URL=https://sync.example.com ./smoke.sh

Required: curl, jq.
Optional: SYNCTER_URL (or BASE_URL), HEALTH_TIMEOUT.
USAGE
}

if [ "$#" -gt 0 ]; then
  case "$1" in
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (this script takes no positional arguments)" ;;
  esac
fi

command -v curl >/dev/null 2>&1 || die "curl is required"
command -v jq   >/dev/null 2>&1 || die "jq is required"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TMP_DIR"' EXIT

DEVICE_ID="smoke-$(date +%s)-$$"

wait_for_health() {
  local deadline=$((SECONDS + HEALTH_TIMEOUT))
  local body=""
  log "Waiting for $BASE_URL/api/v1/health (timeout ${HEALTH_TIMEOUT}s)"
  while [ "$SECONDS" -lt "$deadline" ]; do
    if body="$(curl -fsS --max-time 3 "$BASE_URL/api/v1/health" 2>/dev/null)"; then
      if printf '%s' "$body" | jq -e '.status == "ok"' >/dev/null 2>&1; then
        log "Health OK"
        return 0
      fi
    fi
    sleep 1
  done
  die "health check timed out after ${HEALTH_TIMEOUT}s (last response: ${body:-none})"
}

http_call() {
  # usage: http_call OUT METHOD PATH [DATA]
  local out="$1" method="$2" path="$3" data="${4:-}"
  local args=(-sS --max-time 15 -o "$out" -w '%{http_code}' -X "$method" -H "Content-Type: application/json" -H "X-Restic-Device-ID: $DEVICE_ID")
  if [ -n "$data" ]; then
    args+=(--data "$data")
  fi
  args+=("$BASE_URL$path")
  curl "${args[@]}"
}

wait_for_health

log "Asking for the key derivation settings of a throwaway address"
kdf_body="$(jq -nc --arg e "smoke+$(date +%s)-$$@example.invalid" '{email:$e}')"
kdf_code="$(http_call "$TMP_DIR/kdf.json" POST /api/v1/accounts/kdf "$kdf_body" || true)"
[ "$kdf_code" = "200" ] || die "kdf failed (HTTP ${kdf_code:-curl-error}): $(head -c 500 "$TMP_DIR/kdf.json" 2>/dev/null || true)"
jq -e '.kdf.algorithm == "argon2id"' "$TMP_DIR/kdf.json" >/dev/null || die "kdf response has no argon2id settings"

log "Refusing a sign-in to an account that does not exist"
# A random 32-byte key: the server accepts the format but no account matches it.
key="$(head -c 32 /dev/urandom | base64)"
login_body="$(jq -nc --arg e "smoke+$(date +%s)-$$@example.invalid" --arg k "$key" '{email:$e,signInKey:$k}')"
login_code="$(http_call "$TMP_DIR/login.json" POST /api/v1/accounts/login "$login_body" || true)"
case "$login_code" in
  4??) ;;
  *) die "sign-in to a missing account was not refused (HTTP ${login_code:-curl-error})" ;;
esac

log "Checking that removed password and sync routes answer 404"
for route in "POST /api/v1/auth/signup" "POST /api/v1/auth/login" "GET /api/v1/settings" "GET /api/v1/sync/documents"; do
  method="${route%% *}"
  path="${route#* }"
  code="$(http_call "$TMP_DIR/removed.json" "$method" "$path" "{}" || true)"
  [ "$code" = "404" ] || die "$route answered HTTP ${code:-curl-error}, want 404"
done

log "PASS: health, key derivation, refused sign-in, removed routes"
printf '[smoke] PASS\n'
