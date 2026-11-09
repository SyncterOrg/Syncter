#!/usr/bin/env bash
# Regenerate every build artifact required before testing/building Syncter.
# Generated FFI/Wasm/codegen files are git-ignored and must never be relied on
# from a previous run.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

case "$(uname -s)" in
  Darwin)
    ./build_ffi.sh macos
    ./build_ios_ffi.sh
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

./build_ffi.sh android
./build_ffi.sh web

cd frontend
dart run build_runner build
flutter pub get

echo
echo "[regen] All FFI/Wasm/codegen artifacts regenerated."
echo "[regen] Now run flutter analyze/test and the platform E2E/build commands."
