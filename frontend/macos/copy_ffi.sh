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
/usr/bin/codesign --force --sign "$identity" --timestamp=none "$dest"
echo "Signed embedded FFI dylib with identity: $identity"

# Embed the syncter CLI next to the app (in Contents/Helpers) and sign it.
# Missing CLI is a warning only, so `set -e` does not fail the build.
cli_src="${SRCROOT}/../syncter"
cli_dest="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers/syncter"
if [ -f "$cli_src" ]; then
  mkdir -p "$(dirname "$cli_dest")"
  cp "$cli_src" "$cli_dest"
  chmod +x "$cli_dest"
  /usr/bin/codesign --force --options runtime --sign "$identity" --timestamp=none "$cli_dest"
  echo "Signed embedded syncter CLI with identity: $identity"
else
  echo "warning: $cli_src not found; the app is built without the syncter CLI (run ./build_ffi.sh macos)"
fi
