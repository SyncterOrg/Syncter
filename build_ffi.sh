#!/usr/bin/env bash
# build_ffi.sh — Build the Go FFI shared library and copy it to every
# platform's native directory so Flutter can bundle it at build time.
#
# Usage:
#   ./build_ffi.sh              # build all platforms (auto-detected host)
#   ./build_ffi.sh linux        # build Linux .so only
#   ./build_ffi.sh android      # build Android arm64-v8a + x86_64 .so
#   ./build_ffi.sh ios          # build iOS static archives for Xcode
#   ./build_ffi.sh macos        # build macOS .dylib + universal syncter CLI
#   ./build_ffi.sh windows      # build Windows .dll + syncter CLI
#   ./build_ffi.sh web          # build Go wasm module for Flutter web and
#                               # download the web database files
#
# Desktop targets (linux, macos, windows) also build the `syncter` CLI binary
# and place it inside the app bundle so it ships with the desktop app.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GO_DIR="$SCRIPT_DIR/go"
FRONTEND_DIR="$SCRIPT_DIR/frontend"
FFI_PKG="./cmd/ffi/"
WASM_PKG="./cmd/wasm"
CLI_PKG="./cmd/syncter"
# Version and commit, like 0.9.0-1a2b3c4. copy_ffi.sh (macOS) and
# check_engine.cmake compare the commit.
CLI_VERSION="$("$SCRIPT_DIR/tool/version.sh")"
CLI_VERSION="${CLI_VERSION%+*}-$(git -C "$SCRIPT_DIR" describe --always --dirty --exclude '*' 2>/dev/null || echo dev)"

# ── Colour helpers ─────────────────────────────────────────────────────────────
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()    { echo -e "${GREEN}[FFI]${NC} $*"; }
warn()    { echo -e "${YELLOW}[FFI]${NC} $*"; }
error()   { echo -e "${RED}[FFI]${NC} $*" >&2; }

copy_to() {
  local src="$1" dst_dir="$2" dst_name="$3"
  mkdir -p "$dst_dir"
  cp "$src" "$dst_dir/$dst_name"
  info "  Copied → $dst_dir/$dst_name"
}

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d ' ' -f 1
}

# fetch_web_database_file PACKAGE VERSION SHA256 URL NAME — put one file of the
# web database into frontend/web. VERSION must be the one in pubspec.lock.
fetch_web_database_file() {
  local package="$1" version="$2" sha256="$3" url="$4" out="$FRONTEND_DIR/web/$5"
  local locked
  locked="$(awk -v key="  $package:" \
    '$0 == key { found = 1 } found && $1 == "version:" { gsub(/"/, "", $2); print $2; exit }' \
    "$FRONTEND_DIR/pubspec.lock")"
  if [ "$locked" != "$version" ]; then
    error "pubspec.lock has $package $locked, but this script knows the web file of $version."
    error "Set the version and the SHA-256 of its release file in build_web (build_ffi.sh)."
    return 1
  fi
  if [ -f "$out" ] && [ "$(sha256_of "$out")" = "$sha256" ]; then
    info "  $5 is the one of $package $version"
    return 0
  fi
  info "  Downloading $5 of $package $version …"
  if ! curl --fail --silent --show-error --location -o "$out.download" "$url"; then
    error "Could not download $url"
    return 1
  fi
  if [ "$(sha256_of "$out.download")" != "$sha256" ]; then
    rm -f "$out.download"
    error "$url does not have the expected SHA-256."
    return 1
  fi
  mv "$out.download" "$out"
}

# build_cli GOOS GOARCH OUTPUT [CC] — the syncter CLI (cgo: it links SQLite).
# Uses `env` because `${cc:+CC="$cc"}` is not recognised as an env assignment
# word by bash in command position.
build_cli() {
  local goos="$1" goarch="$2" out="$3" cc="${4:-}"
  (cd "$GO_DIR" && \
    env ${cc:+CC="$cc"} GOOS="$goos" GOARCH="$goarch" CGO_ENABLED=1 \
    go build -trimpath -ldflags "-s -w -X main.version=$CLI_VERSION" \
      -o "$out" $CLI_PKG)
}

# ── Linux ──────────────────────────────────────────────────────────────────────
build_linux() {
  info "Building Linux x86_64 .so …"
  (cd "$GO_DIR" && \
    GOOS=linux GOARCH=amd64 CGO_ENABLED=1 \
    go build -buildmode=c-shared \
      -o librestic_ffi.so $FFI_PKG)
  info "  Built: $GO_DIR/librestic_ffi.so"

  info "Building Linux syncter CLI …"
  build_cli linux amd64 "$GO_DIR/syncter"

  # Linux bundle lib/ (picked up by CMakeLists.txt install step)
  # Also copy into the current debug bundle if it already exists.
  local debug_lib="$FRONTEND_DIR/build/linux/x64/debug/bundle/lib"
  if [ -d "$debug_lib" ]; then
    copy_to "$GO_DIR/librestic_ffi.so" "$debug_lib" "librestic_ffi.so"
    copy_to "$GO_DIR/syncter" "$FRONTEND_DIR/build/linux/x64/debug/bundle/bin" "syncter"
    chmod +x "$FRONTEND_DIR/build/linux/x64/debug/bundle/bin/syncter"
  fi
  local release_lib="$FRONTEND_DIR/build/linux/x64/release/bundle/lib"
  if [ -d "$release_lib" ]; then
    copy_to "$GO_DIR/librestic_ffi.so" "$release_lib" "librestic_ffi.so"
    copy_to "$GO_DIR/syncter" "$FRONTEND_DIR/build/linux/x64/release/bundle/bin" "syncter"
    chmod +x "$FRONTEND_DIR/build/linux/x64/release/bundle/bin/syncter"
  fi
}

# ── macOS ──────────────────────────────────────────────────────────────────────
build_macos() {
  info "Building macOS universal .dylib …"
  # -trimpath as in build_cli: then the CLI reuses what is compiled here.
  local arm64="$GO_DIR/librestic_ffi_arm64.dylib"
  local amd64="$GO_DIR/librestic_ffi_amd64.dylib"
  local out="$GO_DIR/librestic_ffi.dylib"

  (cd "$GO_DIR" && \
    GOOS=darwin GOARCH=arm64 CGO_ENABLED=1 \
    go build -trimpath -buildmode=c-shared -o "$arm64" $FFI_PKG)
  (cd "$GO_DIR" && \
    GOOS=darwin GOARCH=amd64 CGO_ENABLED=1 \
    go build -trimpath -buildmode=c-shared -o "$amd64" $FFI_PKG)

  lipo -create -output "$out" "$arm64" "$amd64"
  rm -f "$arm64" "$amd64"
  info "  Built universal: $out"

  copy_to "$out" "$FRONTEND_DIR" "librestic_ffi.dylib"

  info "Building macOS universal syncter CLI …"
  build_cli darwin arm64 "$GO_DIR/syncter_arm64"
  build_cli darwin amd64 "$GO_DIR/syncter_amd64"
  lipo -create -output "$GO_DIR/syncter" "$GO_DIR/syncter_arm64" "$GO_DIR/syncter_amd64"
  rm -f "$GO_DIR/syncter_arm64" "$GO_DIR/syncter_amd64"
  copy_to "$GO_DIR/syncter" "$FRONTEND_DIR" "syncter"

  # If a debug bundle already exists, embed the dylib and sign it ad-hoc so
  # Xcode's subsequent code-signing step accepts it. Release builds must use
  # the project's real signing identity (CODESIGN_IDENTITY).
  local macos_debug="$FRONTEND_DIR/build/macos/Build/Products/Debug/Syncter.app/Contents/MacOS"
  if [ -d "$macos_debug" ]; then
    copy_to "$out" "$macos_debug" "librestic_ffi.dylib"
    if command -v codesign >/dev/null; then
      codesign --force --sign "${CODESIGN_IDENTITY:--}" "$macos_debug/librestic_ffi.dylib"
      info "  Signed debug dylib (identity: ${CODESIGN_IDENTITY:--})"
      mkdir -p "$macos_debug/../Helpers"
      copy_to "$GO_DIR/syncter" "$macos_debug/../Helpers" "syncter"
      codesign --force --options runtime --sign "${CODESIGN_IDENTITY:--}" "$macos_debug/../Helpers/syncter"
      info "  Signed debug syncter CLI (identity: ${CODESIGN_IDENTITY:--})"
    fi
  fi
}

# ── Android ────────────────────────────────────────────────────────────────────
build_android() {
  info "Building Android JNI shared libraries …"

  # Requires Android NDK; set ANDROID_NDK_HOME or NDK_PATH.
  local ndk="${ANDROID_NDK_HOME:-${NDK_PATH:-}}"
  if [ -z "$ndk" ]; then
    local sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
    if [ -z "$sdk" ] && [ -f "$FRONTEND_DIR/android/local.properties" ]; then
      sdk="$(sed -n 's/^sdk\.dir=//p' "$FRONTEND_DIR/android/local.properties" | head -n 1)"
    fi
    if [ -n "$sdk" ] && [ -d "$sdk/ndk" ]; then
      ndk="$(find "$sdk/ndk" -mindepth 1 -maxdepth 1 -type d -print | sort -V | tail -n 1)"
    fi
  fi
  if [ -z "$ndk" ]; then
    error "No Android NDK found. Install one or set ANDROID_NDK_HOME."
    return 3 # regen_all.sh skips Android on this status
  fi
  info "  NDK: $ndk"

  local api="${ANDROID_API_LEVEL:-24}"
  local jni_dir="$FRONTEND_DIR/android/app/src/main/jniLibs"
  # NDK prebuilt toolchain tags differ per host; pick the matching one.
  local host_tag
  case "$(uname -s)" in
    Darwin)
      # NDK r27/r30 ship darwin-x86_64 even on Apple Silicon (Rosetta); newer
      # packages may ship darwin-arm64. Pick whichever exists.
      if [ -d "$ndk/toolchains/llvm/prebuilt/darwin-arm64" ]; then
        host_tag="darwin-arm64"
      else
        host_tag="darwin-x86_64"
      fi
      ;;
    Linux) host_tag="linux-x86_64" ;;
    MINGW*|MSYS*|CYGWIN*) host_tag="windows-x86_64" ;;
    *) error "Unsupported NDK host: $(uname -s)"; return 1 ;;
  esac
  if [ ! -d "$ndk/toolchains/llvm/prebuilt/$host_tag" ]; then
    error "NDK toolchain not found for host $host_tag under $ndk"
    return 1
  fi

  build_android_abi() {
    local abi="$1" goarch="$2" cc_bin="$3"
    info "  ABI: $abi (GOARCH=$goarch)"
    local out="$GO_DIR/librestic_ffi_${abi}.so"
    (cd "$GO_DIR" && \
      GOOS=android GOARCH="$goarch" CGO_ENABLED=1 \
      CC="$ndk/toolchains/llvm/prebuilt/${host_tag}/bin/${cc_bin}${api}-clang" \
      go build -buildmode=c-shared -o "$out" $FFI_PKG)
    copy_to "$out" "$jni_dir/$abi" "librestic_ffi.so"
    rm -f "$out"
  }

  build_android_abi "arm64-v8a"  "arm64"   "aarch64-linux-android"
  build_android_abi "armeabi-v7a" "arm"    "armv7a-linux-androideabi"
  build_android_abi "x86_64"      "amd64"  "x86_64-linux-android"
  build_android_abi "x86"         "386"    "i686-linux-android"
}

# ── Windows ────────────────────────────────────────────────────────────────────
build_windows() {
  info "Building Windows x86_64 .dll …"
  (cd "$GO_DIR" && \
    GOOS=windows GOARCH=amd64 CGO_ENABLED=1 \
    CC=x86_64-w64-mingw32-gcc \
    go build -buildmode=c-shared \
      -o restic_ffi.dll $FFI_PKG)
  info "  Built: $GO_DIR/restic_ffi.dll"

  info "Building Windows syncter CLI …"
  build_cli windows amd64 "$GO_DIR/syncter.exe" x86_64-w64-mingw32-gcc

  # Copy next to the Windows runner executable (if already built)
  local win_debug="$FRONTEND_DIR/build/windows/x64/runner/Debug"
  if [ -d "$win_debug" ]; then
    copy_to "$GO_DIR/restic_ffi.dll" "$win_debug" "restic_ffi.dll"
    copy_to "$GO_DIR/syncter.exe" "$win_debug/bin" "syncter.exe"
  fi
  local win_release="$FRONTEND_DIR/build/windows/x64/runner/Release"
  if [ -d "$win_release" ]; then
    copy_to "$GO_DIR/restic_ffi.dll" "$win_release" "restic_ffi.dll"
    copy_to "$GO_DIR/syncter.exe" "$win_release/bin" "syncter.exe"
  fi
}

# ── Web / Wasm ────────────────────────────────────────────────────────────────
build_web() {
  info "Building web wasm module …"
  local wasm_out="$FRONTEND_DIR/web/syncter_ffi.wasm"
  local wasm_exec_src
  wasm_exec_src="$(cd "$GO_DIR" && go env GOROOT)/lib/wasm/wasm_exec.js"

  if [ ! -f "$wasm_exec_src" ]; then
    error "Could not find wasm_exec.js at $wasm_exec_src"
    return 1
  fi

  (cd "$GO_DIR" && \
    GOOS=js GOARCH=wasm CGO_ENABLED=0 \
    go build -o "$wasm_out" $WASM_PKG)
  info "  Built: $wasm_out"

  cp "$wasm_exec_src" "$FRONTEND_DIR/web/wasm_exec.js"
  info "  Copied → $FRONTEND_DIR/web/wasm_exec.js"

  # The two files belong together: a worker of an older drift cannot load a
  # newer SQLite module, and the web app then has no database.
  fetch_web_database_file sqlite3 3.7.1 \
    87c1869b533ea4b6daa1f4dc6aa7e9cf3dae6e6ea53f8ed57080c08eb5f64303 \
    https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-3.7.1/sqlite3.wasm \
    sqlite3.wasm
  fetch_web_database_file drift 2.36.0 \
    cebb509de894b51b0d3afb424a4c7576de42f0b0929a2f9fa83711fc029ff46d \
    https://github.com/simolus3/drift/releases/download/drift-2.36.0/drift_worker.js \
    drift_worker.dart.js
}

# ── Regenerate C header ────────────────────────────────────────────────────────
update_header() {
  # The .h is regenerated alongside the first platform's .so/.dylib.
  # Copy the canonical header to both header files in go/.
  local h="$GO_DIR/librestic_ffi.h"
  if [ -f "$h" ]; then
    cp "$h" "$GO_DIR/library.h"
    info "  Header synced: $GO_DIR/library.h"
  fi
}

# ── Entry point ────────────────────────────────────────────────────────────────
TARGET="${1:-auto}"

case "$TARGET" in
  linux)    build_linux;   update_header ;;
  macos)    build_macos;   update_header ;;
  android)  build_android; update_header ;;
  ios)      "$SCRIPT_DIR/build_ios_ffi.sh" ;;
  windows)  build_windows; update_header ;;
  web)      build_web ;;
  all)
    build_linux
    command -v lipo &>/dev/null && build_macos || warn "Skipping macOS (lipo not available)"
    build_windows || warn "Skipping Windows (mingw not available)"
    build_android || warn "Skipping Android (NDK not configured)"
    build_web || warn "Skipping web wasm build"
    update_header
    ;;
  auto)
    case "$(uname -s)" in
      Linux*)  build_linux;   update_header ;;
      Darwin*) build_macos;   update_header ;;
      MINGW*|MSYS*|CYGWIN*) build_windows; update_header ;;
      *) error "Unknown OS. Use: ./build_ffi.sh [linux|macos|android|windows|all]"; exit 1 ;;
    esac
    ;;
  *)
    error "Unknown target '$TARGET'. Use: linux | macos | android | windows | web | all | auto"
    exit 1
    ;;
esac

info "Done."
