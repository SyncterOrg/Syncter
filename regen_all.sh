#!/usr/bin/env bash
# Regenerate every build artifact required before testing/building Syncter.
# Generated FFI/Wasm/codegen files are git-ignored and must never be relied on
# from a previous run.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

# A person who builds one platform rarely has the tools of the others. CI needs
# all of them, so there a missing tool stops the run.
skipped=()
skip() {
  if [ -n "${CI:-}" ]; then
    echo "[regen] $1" >&2
    exit 1
  fi
  skipped+=("$1")
}

(cd frontend && flutter pub get)

case "$(uname -s)" in
  Darwin)
    ./build_ffi.sh macos
    if xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
      ./build_ios_ffi.sh
    else
      skip "iOS: Xcode with the iOS SDK is not installed."
    fi
    ;;
  Linux)
    ./build_ffi.sh linux
    ;;
  MINGW*|MSYS*|CYGWIN*)
    ./build_ffi.sh windows
    ;;
  *)
    echo "Unsupported host for native FFI: $(uname -s)" >&2
    exit 1
    ;;
esac

status=0
./build_ffi.sh android || status=$?
case "$status" in
  0) ;;
  3) skip "Android: no NDK found. Install one or set ANDROID_NDK_HOME." ;;
  *) exit "$status" ;;
esac
./build_ffi.sh web

(cd frontend && dart run build_runner build)

echo
echo "[regen] FFI/Wasm/codegen artifacts regenerated."
for line in ${skipped[@]+"${skipped[@]}"}; do
  echo "[regen] Not built, so do not test it: $line"
done
echo "[regen] Now run flutter analyze/test and the platform E2E/build commands."
