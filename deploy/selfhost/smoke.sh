#!/usr/bin/env bash
# =============================================================================
# Syncter self-host smoke test.
#
#   ./smoke.sh
#   SYNCTER_URL=https://sync.example.com ./smoke.sh
#
# Requires curl and jq. It:
#   1. waits for GET /api/v1/health,
#   2. signs up a throwaway account (or logs in if SMOKE_EMAIL exists),
#   3. stores and reads back an opaque vault document,
#   4. probes the recovery public-key endpoint.
#
# The recovery endpoint returns 503 when RECOVERY_KMS_PRIVATE_KEY_B64 is absent;
# that is reported as a clear SKIP, not a failure.
#
# This creates a real account. Point it at a test instance or use a throwaway
# address; there is no account-delete endpoint.
# =============================================================================
set -euo pipefail
umask 077

BASE_URL="${SYNCTER_URL:-${BASE_URL:-http://127.0.0.1:8080}}"
BASE_URL="${BASE_URL%/}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-60}"
RECOVERY_PUBLIC_KEY_PATH="${RECOVERY_PUBLIC_KEY_PATH:-/api/v1/recovery/kms/public-key}"

log()  { printf '[smoke] %s\n' "$*"; }
warn() { printf '[smoke] WARNING: %s\n' "$*" >&2; }
die()  { printf '[smoke] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Syncter self-host smoke test.

Usage:
  ./smoke.sh
  SYNCTER_URL=https://sync.example.com ./smoke.sh

Required: curl, jq.
Optional: SMOKE_EMAIL, SMOKE_PASSWORD, HEALTH_TIMEOUT,
          RECOVERY_PUBLIC_KEY_PATH (default /api/v1/recovery/kms/public-key).
EOF
}

if [ "$#" -gt 0 ]; then
  case "$1" in
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (this script takes no positional arguments)" ;;
  esac
fi

command -v curl >/dev/null 2>&1 || die "curl is required"
command -v jq   >/dev/null 2>&1 || die "jq is required"

case "$RECOVERY_PUBLIC_KEY_PATH" in
  /*) ;;
  *) die "RECOVERY_PUBLIC_KEY_PATH must start with /" ;;
esac

TMP_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TMP_DIR"' EXIT

EMAIL="${SMOKE_EMAIL:-smoke+$(date +%s)-$$@example.invalid}"
PASSWORD="${SMOKE_PASSWORD:-Smoke-$(date +%s)-${RANDOM}-Aa1!}"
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
  # usage: http_call OUT METHOD PATH [DATA] [AUTH]
  local out="$1" method="$2" path="$3" data="${4:-}" auth="${5:-}"
  local args=(-sS --max-time 15 -o "$out" -w '%{http_code}' -X "$method" -H "Content-Type: application/json" -H "X-Restic-Device-ID: $DEVICE_ID")
  if [ -n "$auth" ]; then
    args+=(-H "Authorization: Bearer $auth")
  fi
  if [ -n "$data" ]; then
    args+=(--data "$data")
  fi
  args+=("$BASE_URL$path")
  curl "${args[@]}"
}

wait_for_health

log "Signing up $EMAIL"
signup_body="$(jq -nc --arg e "$EMAIL" --arg p "$PASSWORD" '{email:$e,password:$p}')"
signup_code="$(http_call "$TMP_DIR/signup.json" POST /api/v1/auth/signup "$signup_body" || true)"
case "$signup_code" in
  200|201) ;;
  409)
    log "Account already exists; continuing with login"
    ;;
  *) die "signup failed (HTTP ${signup_code:-curl-error}): $(head -c 500 "$TMP_DIR/signup.json" 2>/dev/null || true)" ;;
esac

log "Logging in"
login_body="$(jq -nc --arg e "$EMAIL" --arg p "$PASSWORD" '{email:$e,password:$p}')"
login_code="$(http_call "$TMP_DIR/login.json" POST /api/v1/auth/login "$login_body" || true)"
[ "$login_code" = "200" ] || die "login failed (HTTP ${login_code:-curl-error}): $(head -c 500 "$TMP_DIR/login.json" 2>/dev/null || true)"
TOKEN="$(jq -er '.token' "$TMP_DIR/login.json")" || die "login response has no token"
[ -n "$TOKEN" ] || die "empty token"

log "Storing opaque vault document"
vault_value="opaque-$(date +%s)-${RANDOM}-${RANDOM}"
put_body="$(jq -nc --arg v "$vault_value" '{vault:{ciphertext:$v},generation:1}')"
put_code="$(http_call "$TMP_DIR/put.json" PUT /api/v1/vault "$put_body" "$TOKEN" || true)"
[ "$put_code" = "200" ] || die "vault PUT failed (HTTP ${put_code:-curl-error}): $(head -c 500 "$TMP_DIR/put.json" 2>/dev/null || true)"
stored_generation="$(jq -er '.generation' "$TMP_DIR/put.json")" || die "vault PUT response is missing generation"
[ "$stored_generation" -ge 1 ] || die "vault PUT returned an invalid generation"

log "Reading opaque vault document"
get_code="$(http_call "$TMP_DIR/get.json" GET /api/v1/vault "" "$TOKEN" || true)"
[ "$get_code" = "200" ] || die "vault GET failed (HTTP ${get_code:-curl-error}): $(head -c 500 "$TMP_DIR/get.json" 2>/dev/null || true)"
got="$(jq -er '.vault.ciphertext' "$TMP_DIR/get.json")" || die "vault GET response is missing vault.ciphertext"
[ "$got" = "$vault_value" ] || die "vault GET returned a different ciphertext"

log "Checking recovery public-key endpoint $RECOVERY_PUBLIC_KEY_PATH"
recovery_code="$(http_call "$TMP_DIR/recovery.json" GET "$RECOVERY_PUBLIC_KEY_PATH" "" || true)"
case "$recovery_code" in
  200)
    if jq -e 'if type == "string" then (length > 0) else ((.public_key // .publicKey // .recovery_public_key // .recoveryPublicKey // .key // "") | (type == "string") and (length > 0)) end' \
        "$TMP_DIR/recovery.json" >/dev/null 2>&1; then
      log "Recovery public key OK"
    else
      die "recovery public-key endpoint returned 200 but no public key field"
    fi
    ;;
  401|403)
    # Some builds protect the key endpoint. Retry with the session token; a
    # public endpoint should not need it, but tolerate it rather than fail.
    warn "recovery public-key endpoint requires auth (HTTP $recovery_code); retrying with session"
    recovery_code="$(http_call "$TMP_DIR/recovery.json" GET "$RECOVERY_PUBLIC_KEY_PATH" "" "$TOKEN" || true)"
    if [ "$recovery_code" = "200" ] && jq -e 'if type == "string" then (length > 0) else ((.public_key // .publicKey // .recovery_public_key // .recoveryPublicKey // .key // "") | (type == "string") and (length > 0)) end' "$TMP_DIR/recovery.json" >/dev/null 2>&1; then
      log "Recovery public key OK (authenticated)"
    else
      die "recovery public-key endpoint failed with auth (HTTP ${recovery_code:-curl-error})"
    fi
    ;;
  404|501)
    warn "recovery public-key endpoint not implemented yet (HTTP $recovery_code); SKIPPED"
    warn "Set RECOVERY_PUBLIC_KEY_PATH when the recovery routes are available."
    ;;
  *)
    die "unexpected recovery public-key response (HTTP ${recovery_code:-curl-error}): $(head -c 500 "$TMP_DIR/recovery.json" 2>/dev/null || true)"
    ;;
esac

log "PASS: health, signup, login, opaque-vault PUT/GET"
printf '[smoke] PASS (recovery endpoint: %s)\n' "$recovery_code"
