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
