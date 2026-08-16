#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRONTEND_DIR="$ROOT_DIR/frontend"
GO_DIR="$ROOT_DIR/go"
COMPOSE_FILE="$GO_DIR/tests/integration/docker-compose.yml"
DEVICE_ID=""
REAL_OAUTH_FILE=""
KEEP_TARGETS=0

usage() {
  cat <<'USAGE'
Usage: tool/run_target_tests.sh [options]

Runs target-backed Go tests and actual-app Patrol journeys by default.

Options:
  --device ID            Android device/emulator ID (defaults to first adb device)
  --keep-targets         Leave the Docker test stack and data volumes running
  --real-oauth FILE      Run only the opt-in real OneDrive journey using a
                         gitignored dart-define JSON file
  -h, --help             Show this help
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --device)
      DEVICE_ID="${2:-}"
      shift 2
      ;;
    --keep-targets)
      KEEP_TARGETS=1
      shift
      ;;
    --real-oauth)
      REAL_OAUTH_FILE="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

for command_name in flutter dart docker adb; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Required command not found: $command_name" >&2
    exit 1
  fi
done

if [ -d /usr/lib/jvm/java-17-openjdk ]; then
  export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
  export PATH="$JAVA_HOME/bin:$PATH"
fi

if [ -z "$DEVICE_ID" ]; then
  DEVICE_ID="$(adb devices | awk 'NR > 1 && $2 == "device" { print $1; exit }')"
fi
if [ -z "$DEVICE_ID" ]; then
  echo "No ready Android device found. Start an emulator or attach a device." >&2
  exit 1
fi

cleanup() {
  local status="${1:-0}"
  set +e
  if [ "$status" -ne 0 ] && [ -n "$DEVICE_ID" ]; then
    local artifact_dir="$FRONTEND_DIR/build/integration-artifacts"
    mkdir -p "$artifact_dir"
    adb -s "$DEVICE_ID" exec-out screencap -p \
      >"$artifact_dir/android-failure.png" 2>/dev/null || true
    adb -s "$DEVICE_ID" logcat -d -t 800 \
      >"$artifact_dir/android-failure.logcat.txt" 2>/dev/null || true
    echo "Android failure artifacts: $artifact_dir" >&2
  fi
  if [ "$KEEP_TARGETS" -eq 0 ] && [ -z "$REAL_OAUTH_FILE" ]; then
    docker compose -f "$COMPOSE_FILE" down -v --remove-orphans
  fi
  # Preserve the test result even if a best-effort cleanup command happens to
  # return a non-zero status. The failure artifacts above are useful only when
  # the runner still reports the original Patrol/target failure to CI.
  return "$status"
}
trap 'cleanup $?' EXIT

cd "$FRONTEND_DIR"
flutter pub get
cd "$ROOT_DIR"
./build_ffi.sh android

if [ -n "$REAL_OAUTH_FILE" ]; then
  if [ ! -f "$REAL_OAUTH_FILE" ]; then
    echo "Real OAuth configuration file not found: $REAL_OAUTH_FILE" >&2
    exit 1
  fi
  cd "$FRONTEND_DIR"
  PATROL_ANALYTICS_ENABLED=false dart run patrol_cli:main test \
    --target patrol_test/oauth_real_test.dart \
    --device "$DEVICE_ID" \
    --dart-define-from-file "$REAL_OAUTH_FILE"
  exit 0
fi

docker compose -f "$COMPOSE_FILE" up -d --build --wait --remove-orphans
docker compose -f "$COMPOSE_FILE" exec -T minio \
  mc alias set syncter http://localhost:9000 minioadmin minioadmin
docker compose -f "$COMPOSE_FILE" exec -T minio \
  mc mb --ignore-existing syncter/syncter-e2e

cd "$GO_DIR"
SYNCTER_REQUIRE_TARGETS=1 go test \
  ./cmd/server ./tests/oauthmock ./tests/integration

for port in 1445 12222 18080 18081 18082 18083 19000; do
  adb -s "$DEVICE_ID" reverse "tcp:$port" "tcp:$port"
done
adb -s "$DEVICE_ID" shell am start \
  -n com.android.chrome/com.google.android.apps.chrome.Main \
  --ez skip_first_run true >/dev/null
adb -s "$DEVICE_ID" shell input keyevent KEYCODE_HOME

cd "$FRONTEND_DIR"
PATROL_ANALYTICS_ENABLED=false dart run patrol_cli:main test \
  --device "$DEVICE_ID" \
  --exclude-tags real-oauth \
  --dart-define SYNC_SERVER_URL=http://localhost:18080 \
  --dart-define GOOGLE_DRIVE_API_BASE_URL=http://localhost:18081/drive/v3 \
  --dart-define ONEDRIVE_API_BASE_URL=http://localhost:18081/v1.0 \
  --dart-define DROPBOX_API_BASE_URL=http://localhost:18081/2
