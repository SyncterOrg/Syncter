#!/usr/bin/env bash
# App-driven performance run: drives the real Syncter macOS app through
# integration_test/perf_journey_test.dart against a real remote and saves
# per-action timings to build/perf/app-<target>-<time>.json.
#
#   tool/perf/app_perf.sh --target r2            # Cloudflare R2 (S3 API)
#   tool/perf/app_perf.sh --target minio         # MinIO on PERF_HOST
#   tool/perf/app_perf.sh --target sftp          # SFTP on PERF_HOST
#   tool/perf/app_perf.sh --target gdrive        # Google Drive, signed in through the app
#   tool/perf/app_perf.sh --target onedrive      # OneDrive, signed in through the app
#   tool/perf/app_perf.sh --target r2 --baseline build/perf/app-r2-OLD.json
#   tool/perf/app_perf.sh --target r2 --mode profile   # optimised build: real UI timing
#   tool/perf/app_perf.sh --target sftp --files 20000 --large-mib 256  # bigger dataset
#   tool/perf/app_perf.sh --target onedrive --rclone-log  # rclone debug log (throttling, retries)
#   tool/perf/app_perf.sh --target onedrive --mode profile --go-trace  # every storage request, timed
#
# Settings come from ~/.config/syncter-perf/{r2,targets}.env (see
# tool/perf/targets.env.example and docs/performance.md). The app talks to
# the production sync server (PERF_SYNC_SERVER_URL overrides it). Google
# Drive and OneDrive sign in through the app: the first run opens the
# browser for consent and later runs reuse the connection it saved. The test
# adds a uniquely named backup location and removes it from the app at the
# end; its repository and sync copy stay on the remote.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TARGET=r2
BASELINE=""
DEVICE=macos
SKIP_FFI=0
MODE=debug
FILES=1500
LARGE_MIB=8
while [ "$#" -gt 0 ]; do
  case "$1" in
    --target) TARGET="$2"; shift 2 ;;
    --baseline) BASELINE="$2"; shift 2 ;;
    --device) DEVICE="$2"; shift 2 ;;
    --skip-ffi) SKIP_FFI=1; shift ;;
    --mode) MODE="$2"; shift 2 ;;
    --files) FILES="$2"; shift 2 ;;
    --large-mib) LARGE_MIB="$2"; shift 2 ;;
    # The app reads this at start (go/internal/rclone): rclone's own log,
    # e.g. "Too many requests. Trying again in N seconds", in the run log.
    --rclone-log) export SYNCTER_RCLONE_LOG_LEVEL=DEBUG; shift ;;
    # Go's diagnostic log, including a "[storage-op] <op> <path> <ms>ms"
    # line per storage request. Use with --mode profile: flutter test (debug
    # mode) does not forward the app's native output to the log.
    --go-trace) export SYNCTER_DEBUG=1; shift ;;
    -h|--help) sed -n 2,16p "$0"; exit 0 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done

for f in "$HOME/.config/syncter-perf/r2.env" "$HOME/.config/syncter-perf/targets.env"; do
  # shellcheck disable=SC1090
  [ -f "$f" ] && set -a && . "$f" && set +a
done
HOST="${PERF_HOST:-192.0.2.17}"

DEFINES=("PERF_SMALL_FILES=$FILES" "PERF_LARGE_MIB=$LARGE_MIB"
  "SYNC_SERVER_URL=${PERF_SYNC_SERVER_URL:-https://api.syncter.com}")
case "$TARGET" in
  r2)
    : "${R2_ENDPOINT:?set R2_* in ~/.config/syncter-perf/r2.env}"
    DEFINES+=(PERF_TARGET=s3 "PERF_S3_URL=$R2_ENDPOINT" PERF_S3_REGION=auto
      "PERF_S3_KEY=$R2_ACCESS_KEY_ID" "PERF_S3_SECRET=$R2_SECRET_ACCESS_KEY" "PERF_S3_BUCKET=$R2_BUCKET") ;;
  minio)
    DEFINES+=(PERF_TARGET=s3 "PERF_S3_URL=${PERF_MINIO_URL:-http://$HOST:19000}" PERF_S3_REGION=us-east-1
      "PERF_S3_KEY=${PERF_MINIO_KEY:-minioadmin}" "PERF_S3_SECRET=${PERF_MINIO_SECRET:-minioadmin}"
      "PERF_S3_BUCKET=${PERF_MINIO_BUCKET:-syncter-perf}") ;;
  sftp)
    DEFINES+=(PERF_TARGET=sftp "PERF_SFTP_HOST=$HOST" "PERF_SFTP_PORT=${PERF_SFTP_PORT:-12222}"
      "PERF_SFTP_USER=${PERF_SFTP_USER:-backup-user}" "PERF_SFTP_PASS=${PERF_SFTP_PASS:-backup123}"
      PERF_SFTP_ROOT=/srv/data) ;;
  gdrive) DEFINES+=(PERF_TARGET=google) ;;
  onedrive) DEFINES+=(PERF_TARGET=onedrive) ;;
  *) echo "unknown target $TARGET (r2 | minio | sftp | gdrive | onedrive)" >&2; exit 2 ;;
esac

# The credentials are compiled into the test build, so they go through a
# private file rather than the process list.
DEFINES_FILE="$(mktemp)"
LOG="$(mktemp)"
trap 'rm -f "$DEFINES_FILE"' EXIT
python3 - "$DEFINES_FILE" "${DEFINES[@]}" <<'PY'
import json, sys
json.dump(dict(item.split("=", 1) for item in sys.argv[2:]), open(sys.argv[1], "w"))
PY

if [ "$SKIP_FFI" -eq 0 ] && [ "$DEVICE" = macos ]; then
  "$ROOT/build_ffi.sh" macos
fi

# Flutter draws no frames for a covered window and the UI test waits on
# frames, so a run stalls whenever another window covers the app; macOS App
# Nap also throttles a hidden app's timers, CPU and I/O. For the run, keep
# the window above other windows and App Nap off, then restore both.
PREFS="$HOME/Library/Containers/org.syncter.app/Data/Library/Preferences/org.syncter.app"
SAVED_PREFS=()
for key in NSAppSleepDisabled SyncterPerfWindowOnTop; do
  SAVED_PREFS+=("$key=$(defaults read "$PREFS" "$key" 2>/dev/null || true)")
  defaults write "$PREFS" "$key" -bool YES
done
restore_prefs() {
  for entry in "${SAVED_PREFS[@]}"; do
    key="${entry%%=*}" value="${entry#*=}"
    if [ -z "$value" ]; then defaults delete "$PREFS" "$key" 2>/dev/null || true
    else defaults write "$PREFS" "$key" -bool "$value"; fi
  done
}
trap 'rm -f "$DEFINES_FILE"; restore_prefs' EXIT

# OneDrive sign-in returns through a syncter:// link, which macOS hands to
# its preferred registered copy of the app (with Debug, Profile and Release
# builds side by side, often not the one under test: the link then launched
# a blank debug window and the run never got its token). Register only the
# build this run uses.
if [ "$DEVICE" = macos ]; then
  LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  UNDER_TEST=$([ "$MODE" = profile ] && echo Profile || echo Debug)
  for copy in Debug Profile Release; do
    app="$ROOT/frontend/build/macos/Build/Products/$copy/Syncter.app"
    [ -d "$app" ] || continue
    # -u fails on a copy that is not registered; that is the goal anyway.
    if [ "$copy" = "$UNDER_TEST" ]; then "$LSREGISTER" -f "$app" 2>/dev/null || true
    else "$LSREGISTER" -u "$app" 2>/dev/null || true; fi
  done
fi

cd "$ROOT/frontend"
RESPONSE="$ROOT/frontend/build/integration_response_data.json"
rm -f "$RESPONSE"
if [ "$MODE" = profile ]; then
  # Optimised Dart without debug logging: how the app really performs.
  flutter drive --profile -d "$DEVICE" --driver=test_driver/integration_test.dart \
    --target=integration_test/perf_journey_test.dart \
    --dart-define-from-file="$DEFINES_FILE" 2>&1 | tee "$LOG"
else
  # Debug build: unoptimised Dart with provider logging, so UI-bound steps
  # read high; network and native work are what the build ships.
  flutter test integration_test/perf_journey_test.dart -d "$DEVICE" \
    --dart-define-from-file="$DEFINES_FILE" 2>&1 | tee "$LOG"
fi

OUT="$ROOT/build/perf/app-$TARGET-$MODE-$(date +%Y%m%d-%H%M%S).json"
mkdir -p "$(dirname "$OUT")"
python3 - "$LOG" "$OUT" "$TARGET" "$RESPONSE" <<'PY'
import json, os, sys
if os.path.exists(sys.argv[4]):  # flutter drive writes the report data here
    data = json.load(open(sys.argv[4]))
else:
    lines = [l for l in open(sys.argv[1], errors="replace") if "[PerfResult] " in l]
    if not lines:
        sys.exit("no [PerfResult] line: the journey failed, see the log above")
    data = json.loads(lines[-1].split("[PerfResult] ", 1)[1])
result = {"runs": [{"target": sys.argv[3], "files": data["files"], "bytes": data["bytes"], "results": data["perf"]}]}
json.dump(result, open(sys.argv[2], "w"), indent=2)
for r in data["perf"]:
    print(f"  {r['step']:<62} {r['ms']:>8} ms")
print(f"results: {sys.argv[2]}")
PY
rm -f "$LOG"

if [ -n "$BASELINE" ]; then
  python3 "$ROOT/tool/perf/compare.py" "$OUT" "$BASELINE"
fi
