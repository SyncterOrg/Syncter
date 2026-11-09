#!/usr/bin/env bash
# Build the Go restic FFI static archives for iOS Simulator + device and link
# them through ios/Runner/FFI.xcconfig. DynamicLibrary.process() resolves the
# exported C symbols on iOS.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GO_DIR="$ROOT/go"
OUT="$ROOT/frontend/ios/FFI"
MIN_IOS="${IOS_DEPLOYMENT_TARGET:-15.0}"
mkdir -p "$OUT"

build() {
  local sdk="$1" arch="$2" min_flag="$3" out="$4"
  local sdk_path clang
  sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
  clang="$(xcrun --sdk "$sdk" -f clang)"
  echo "[iOS FFI] $sdk/$arch → $out"
  (
    cd "$GO_DIR"
    CGO_ENABLED=1 GOOS=ios GOARCH="$arch" CC="$clang" \
      CGO_CFLAGS="-isysroot $sdk_path -m$min_flag=$MIN_IOS -arch $arch" \
      CGO_LDFLAGS="-isysroot $sdk_path -m$min_flag=$MIN_IOS -arch $arch -lresolv" \
      go build -buildmode=c-archive -o "$out" ./cmd/ffi/
  )
}

SIM_ARM="$OUT/librestic_ffi_sim_arm64.a"
DEV_ARM="$OUT/librestic_ffi_device_arm64.a"

build iphonesimulator arm64 ios-simulator-version-min "$SIM_ARM"
build iphoneos arm64 iphoneos-version-min "$DEV_ARM"

# Intel Macs still run x86_64 simulators. Build and lipo when possible.
if [ "$(uname -m)" = "x86_64" ] || [ "${IOS_BUILD_X86_64:-0}" = "1" ]; then
  SIM_X86="$OUT/librestic_ffi_sim_x86_64.a"
  build iphonesimulator amd64 ios-simulator-version-min "$SIM_X86"
  lipo -create "$SIM_ARM" "$SIM_X86" -output "$SIM_ARM"
  rm -f "$SIM_X86"
fi

echo "[iOS FFI] archives:"
ls -lh "$SIM_ARM" "$DEV_ARM"
echo "[iOS FFI] link config: frontend/ios/Runner/FFI.xcconfig"
