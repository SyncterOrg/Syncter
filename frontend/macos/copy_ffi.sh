#!/bin/sh
# Embed and sign the Go FFI dylib before Xcode signs the app bundle. Xcode
# does not manage this dylib as a normal framework, so doing it here prevents
# "code object is not signed at all" failures and stale unsigned copies.
set -euo pipefail

src="${SRCROOT}/../librestic_ffi.dylib"
dest="${TARGET_BUILD_DIR}/${EXECUTABLE_FOLDER_PATH}/librestic_ffi.dylib"

if [ ! -f "$src" ]; then
  echo "error: missing $src; run ./build_ffi.sh macos from the repo root" >&2
  exit 1
fi

mkdir -p "$(dirname "$dest")"
cp "$src" "$dest"

identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [ -z "$identity" ]; then
  identity="-"
fi
# Apple notarizes only code with a signed time. Its server gives one to a real
# identity; an ad-hoc signature has none.
timestamp="--timestamp=none"
if [ "$identity" != "-" ] && [ "${CONFIGURATION:-}" = "Release" ]; then
  timestamp="--timestamp"
fi
/usr/bin/codesign --force --sign "$identity" "$timestamp" "$dest"
echo "Signed embedded FFI dylib with identity: $identity"

# Embed the syncter CLI next to the app (in Contents/Helpers) and sign it.
# A Debug app may go without it; every other build needs the one that
# build_ffi.sh made from this version of the source.
cli_src="${SRCROOT}/../syncter"
cli_dest="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers/syncter"
if [ "${CONFIGURATION:-}" != "Debug" ]; then
  if [ ! -f "$cli_src" ]; then
    echo "error: missing $cli_src; run ./build_ffi.sh macos from the repo root" >&2
    exit 1
  fi
  expected="$(git -C "$SRCROOT" describe --always --dirty --exclude '*' 2>/dev/null || echo dev)"
  actual="$("$cli_src" version || echo "not usable")"
  # The build itself may touch tracked files, so "-dirty" says nothing here.
  commit="${actual%-dirty}"
  if [ "${commit##*-}" != "${expected%-dirty}" ]; then
    echo "error: the engine and the syncter CLI are not built from this version of the source (the CLI is \"$actual\", the source is \"$expected\"); run ./build_ffi.sh macos from the repo root" >&2
    exit 1
  fi
fi
if [ -f "$cli_src" ]; then
  mkdir -p "$(dirname "$cli_dest")"
  cp "$cli_src" "$cli_dest"
  chmod +x "$cli_dest"
  /usr/bin/codesign --force --options runtime --sign "$identity" "$timestamp" "$cli_dest"
  echo "Signed embedded syncter CLI with identity: $identity"
else
  echo "warning: $cli_src not found; the app is built without the syncter CLI (run ./build_ffi.sh macos)"
fi
