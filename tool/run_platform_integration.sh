#!/usr/bin/env bash
# Run the shared real-app integration journey on any Flutter platform.
#
# Examples:
#   ./tool/run_platform_integration.sh --platform linux --scenario target
#   ./tool/run_platform_integration.sh --platform web --scenario smoke
#   ./tool/run_platform_integration.sh --platform android --device emulator-5554

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRONTEND_DIR="$ROOT_DIR/frontend"
COMPOSE_FILE="$ROOT_DIR/go/tests/integration/docker-compose.yml"

platform=""
scenario="smoke"
device=""
server_url="http://localhost:18080"
s3_url="http://localhost:19000"
s3_bucket="syncter-e2e"
target_provider="s3"
start_targets=false
keep_targets=false
skip_build=false
test_state_dir=""
runner_tmp_dir=""
runner_tmp_link=""
web_driver_pid=""
web_driver_log=""
web_browser_pids_before=""

usage() {
  sed -n '1,18p' "$0"
  cat <<'EOF'

Options:
  --platform <web|linux|android|ios|macos|windows>  Required target platform.
  --scenario <smoke|target>                         Default: smoke.
  --device <id>                                     Flutter device id/name.
  --server-url <url>                                Default: http://localhost:18080.
  --s3-url <url>                                    Default: http://localhost:19000.
  --s3-bucket <name>                                Default: syncter-e2e.
  --target-provider <s3>                            Shared journey provider.
  --start-targets                                   Start the Docker target stack.
  --keep-targets                                    Keep a stack started here running.
  --skip-build                                      Reuse existing FFI/Wasm output.
  -h, --help                                        Show this help.

The target-backed journey is intentionally S3/MinIO here. Patrol owns the
provider-specific SFTP, SMB, WebDAV, and OAuth journeys; this runner verifies
the same app-level flow on every Flutter platform.
EOF
}

die() {
  echo "[platform-integration] ERROR: $*" >&2
  exit 1
}

info() { echo "[platform-integration] $*"; }

while (($# > 0)); do
  case "$1" in
    --platform)
      (($# >= 2)) || die "--platform requires a value"
      platform="$2"
      shift 2
      ;;
    --scenario)
      (($# >= 2)) || die "--scenario requires a value"
      scenario="$2"
      shift 2
      ;;
    --device)
      (($# >= 2)) || die "--device requires a value"
      device="$2"
      shift 2
      ;;
    --server-url)
      (($# >= 2)) || die "--server-url requires a value"
      server_url="$2"
      shift 2
      ;;
    --s3-url)
      (($# >= 2)) || die "--s3-url requires a value"
      s3_url="$2"
      shift 2
      ;;
    --s3-bucket)
      (($# >= 2)) || die "--s3-bucket requires a value"
      s3_bucket="$2"
      shift 2
      ;;
    --target-provider)
      (($# >= 2)) || die "--target-provider requires a value"
      target_provider="$2"
      shift 2
      ;;
    --start-targets)
      start_targets=true
      shift
      ;;
    --keep-targets)
      keep_targets=true
      shift
      ;;
    --skip-build)
      skip_build=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option '$1' (use --help)"
      ;;
  esac
done

case "$platform" in
  web|linux|android|ios|macos|windows) ;;
  '') die "--platform is required" ;;
  *) die "Unsupported platform '$platform'" ;;
esac

case "$scenario" in
  smoke|target) ;;
  *) die "Unsupported scenario '$scenario' (expected smoke or target)" ;;
esac

if [[ "$scenario" == target ]]; then
  test_timeout_seconds=420
else
  test_timeout_seconds=240
fi

if [[ "$target_provider" != s3 ]]; then
  die "The shared journey supports only --target-provider s3; use Patrol for other targets."
fi

command -v flutter >/dev/null 2>&1 || die "Flutter is required."
command -v curl >/dev/null 2>&1 || die "curl is required to verify the real sync server."

# Flutter's web compiler can use several hundred MB of temporary files. Keep
# this run isolated on the workspace volume instead of a shared /tmp that may
# be full from unrelated test suites.
runner_tmp_dir="$(mktemp -d "$ROOT_DIR/.platform-integration-tmp.XXXXXX")"
runner_tmp_link="/tmp/syncter-platform-tmp-$$"
ln -s "$runner_tmp_dir" "$runner_tmp_link"
export TMPDIR="$runner_tmp_link"

if [[ "$start_targets" == true ]]; then
  command -v docker >/dev/null 2>&1 || die "Docker is required with --start-targets."
  info "Starting real target stack"
  docker compose -f "$COMPOSE_FILE" up -d --build --wait --remove-orphans
fi

cleanup() {
  local status="${1:-0}"
  set +e
  if [[ -n "$web_driver_pid" ]]; then
    kill "$web_driver_pid" >/dev/null 2>&1
    wait "$web_driver_pid" >/dev/null 2>&1
  fi
  if [[ "$platform" == web ]]; then
    # Flutter launches Chrome itself, so Chrome is not a child of the
    # ChromeDriver process we own. Remove only temp-profile browsers created
    # after this runner started; preserve any pre-existing developer session.
    while read -r browser_pid; do
      [[ -z "$browser_pid" ]] && continue
      if ! grep -qxF "$browser_pid" <<<"$web_browser_pids_before"; then
        kill -TERM "$browser_pid" >/dev/null 2>&1 || true
      fi
    done < <(pgrep -f "$TMPDIR/.*chrome_device" || true)
  fi
  if [[ "$status" -ne 0 && -n "$web_driver_log" && -f "$web_driver_log" ]]; then
    info "ChromeDriver log from the failed run:"
    sed -n '1,160p' "$web_driver_log" >&2
  fi
  if [[ -n "$web_driver_log" ]]; then
    rm -f -- "$web_driver_log"
  fi
  if [[ "$start_targets" == true && "$keep_targets" == false ]]; then
    info "Stopping target stack started by this runner"
    docker compose -f "$COMPOSE_FILE" down -v --remove-orphans >/dev/null
  fi
  if [[ -n "$test_state_dir" ]]; then
    rm -rf -- "$test_state_dir"
  fi
  if [[ -n "$runner_tmp_dir" ]]; then
    rm -rf -- "$runner_tmp_dir"
  fi
  if [[ -n "$runner_tmp_link" ]]; then
    rm -f -- "$runner_tmp_link"
  fi
}
trap 'cleanup $?' EXIT

info "Checking real sync server at $server_url"
curl --fail --silent --show-error --max-time 10 "$server_url/api/v1/health" >/dev/null \
  || die "Sync server is unavailable at $server_url. Start the Docker stack or pass --server-url."

if [[ "$scenario" == target ]]; then
  info "Checking real S3 target at $s3_url"
  curl --fail --silent --show-error --max-time 10 "$s3_url/minio/health/ready" >/dev/null \
    || die "S3/MinIO target is unavailable at $s3_url. Start the Docker stack or pass --s3-url."

  command -v docker >/dev/null 2>&1 \
    || die "Docker is required to provision the real MinIO bucket."
  info "Provisioning MinIO bucket $s3_bucket"
  docker compose -f "$COMPOSE_FILE" exec -T minio \
    mc alias set syncter http://localhost:9000 minioadmin minioadmin >/dev/null
  docker compose -f "$COMPOSE_FILE" exec -T minio \
    mc mb --ignore-existing "syncter/$s3_bucket" >/dev/null
fi

(cd "$FRONTEND_DIR" && flutter pub get)

if [[ "$platform" == web ]]; then
  web_browser_pids_before="$(pgrep -f "$TMPDIR/.*chrome_device" || true)"
  if ! curl --fail --silent --max-time 1 http://localhost:4444/status >/dev/null 2>&1; then
    command -v chromedriver >/dev/null 2>&1 \
      || die "ChromeDriver is required for web integration tests."
    web_driver_log="$(mktemp "${TMPDIR:-/tmp}/syncter-chromedriver.XXXXXX.log")"
    info "Starting ChromeDriver on port 4444"
    chromedriver --port=4444 >"$web_driver_log" 2>&1 &
    web_driver_pid="$!"
    for _ in {1..50}; do
      if curl --fail --silent --max-time 1 http://localhost:4444/status >/dev/null 2>&1; then
        break
      fi
      sleep 0.1
    done
    curl --fail --silent --max-time 1 http://localhost:4444/status >/dev/null 2>&1 \
      || die "ChromeDriver did not become ready; see the log emitted below."
  else
    info "Using the existing ChromeDriver on port 4444"
  fi
fi

# Keep desktop runs hermetic without touching a developer's real Syncter
# profile. Drift's native connection follows XDG_DATA_HOME on Linux.
if [[ "$platform" == linux ]]; then
  test_state_dir="$(mktemp -d "${TMPDIR:-/tmp}/syncter-platform-test.XXXXXX")"
  export XDG_DATA_HOME="$test_state_dir/data"
  export XDG_CONFIG_HOME="$test_state_dir/config"
  export XDG_CACHE_HOME="$test_state_dir/cache"
  mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
fi

if [[ "$skip_build" == false ]]; then
  case "$platform" in
    web)
      info "Building the Go WASM repository transport"
      "$ROOT_DIR/build_ffi.sh" web
      ;;
    linux)
      info "Building the Linux FFI repository transport"
      "$ROOT_DIR/build_ffi.sh" linux
      ;;
    android)
      info "Building Android JNI repository transports"
      "$ROOT_DIR/build_ffi.sh" android
      ;;
    macos)
      [[ "$(uname -s)" == Darwin ]] || die "macOS tests must run on macOS."
      "$ROOT_DIR/build_ffi.sh" macos
      ;;
    windows)
      [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* || "$(uname -s)" == CYGWIN* ]] \
        || die "Windows tests must run on Windows."
      "$ROOT_DIR/build_ffi.sh" windows
      ;;
    ios)
      [[ "$(uname -s)" == Darwin ]] || die "iOS tests must run on macOS."
      ;;
  esac
fi

if [[ "$platform" == web ]]; then
  app_variant=web_standalone
else
  app_variant=native
fi
if [[ "$scenario" == target ]]; then
  target_backed=true
else
  target_backed=false
fi

defines=(
  "--dart-define=APP_VARIANT=$app_variant"
  "--dart-define=SYNC_SERVER_URL=$server_url"
  "--dart-define=SYNCTER_TARGET_BACKED=$target_backed"
  "--dart-define=SYNCTER_TARGET_PROVIDER=$target_provider"
  "--dart-define=SYNCTER_TARGET_S3_PROVIDER=MinIO"
  "--dart-define=SYNCTER_TARGET_S3_URL=$s3_url"
  "--dart-define=SYNCTER_TARGET_S3_BUCKET=$s3_bucket"
  "--dart-define=SYNCTER_TARGET_ACCESS_KEY=minioadmin"
  "--dart-define=SYNCTER_TARGET_SECRET_KEY=minioadmin"
)

entrypoint="integration_test/${platform}_test.dart"
device_args=()
if [[ -n "$device" ]]; then
  device_args=(-d "$device")
elif [[ "$platform" == linux || "$platform" == macos || "$platform" == windows ]]; then
  # Desktop device IDs are stable and avoid Flutter silently selecting an
  # unrelated connected Android emulator.
  device_args=(-d "$platform")
elif [[ "$platform" == android || "$platform" == ios ]]; then
  die "--device is required for $platform (for example --device emulator-5554)."
fi

if [[ "$platform" == android ]]; then
  command -v adb >/dev/null 2>&1 || die "adb is required for Android integration tests."
  info "Forwarding Android localhost traffic to the real test services"
  adb -s "$device" reverse tcp:18080 tcp:18080
  if [[ "$scenario" == target ]]; then
    adb -s "$device" reverse tcp:19000 tcp:19000
  fi
fi

info "Running $scenario integration journey on $platform"
command -v timeout >/dev/null 2>&1 \
  || die "coreutils timeout is required to bound Flutter integration runs."
if [[ "$platform" == web ]]; then
  (cd "$FRONTEND_DIR" && timeout --signal=TERM --kill-after=15s \
    "${test_timeout_seconds}s" flutter drive \
    --no-pub \
    --driver=test_driver/integration_test.dart \
    --target="$entrypoint" \
    -d chrome \
    "${defines[@]}")
else
  (cd "$FRONTEND_DIR" && timeout --signal=TERM --kill-after=15s \
    "${test_timeout_seconds}s" flutter test \
    --no-pub \
    "${device_args[@]}" \
    "$entrypoint" \
    "${defines[@]}")
fi

info "Completed $platform/$scenario integration journey"
