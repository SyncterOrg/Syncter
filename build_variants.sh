#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRONTEND_DIR="$SCRIPT_DIR/frontend"
GO_DIR="$SCRIPT_DIR/go"
SERVER_WEB_DIR="$GO_DIR/cmd/server/embedded_web"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${GREEN}[BUILD]${NC} $*"; }
warn()  { echo -e "${YELLOW}[BUILD]${NC} $*"; }
error() { echo -e "${RED}[BUILD]${NC} $*" >&2; }

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    error "Required command not found: $1"
    exit 1
  fi
}

host_os() {
  case "$(uname -s)" in
    Linux*) echo "linux" ;;
    Darwin*) echo "macos" ;;
    MINGW*|MSYS*|CYGWIN*) echo "windows" ;;
    *) echo "unknown" ;;
  esac
}

ensure_flutter() {
  require_cmd flutter
}

ensure_go() {
  require_cmd go
}

copy_embedded_web_assets() {
  info "Copying embedded web assets into Go server bundle directory"
  mkdir -p "$SERVER_WEB_DIR"
  find "$SERVER_WEB_DIR" -mindepth 1 ! -name '.gitignore' ! -name 'placeholder.html' -delete
  cp -R "$FRONTEND_DIR/build/web/." "$SERVER_WEB_DIR/"
}

build_server() {
  ensure_go
  info "Building Go sync server"
  (cd "$GO_DIR" && go build ./cmd/server)
}

build_web_standalone() {
  ensure_flutter
  info "Building standalone Flutter web client"
  "$SCRIPT_DIR/build_ffi.sh" web
  (cd "$FRONTEND_DIR" && flutter build web --dart-define=APP_VARIANT=web_standalone)
}

build_web_embedded() {
  ensure_flutter
  info "Building embedded Flutter web client"
  "$SCRIPT_DIR/build_ffi.sh" web
  (cd "$FRONTEND_DIR" && flutter build web --dart-define=APP_VARIANT=web_embedded)
  copy_embedded_web_assets
}

build_linux() {
  if [ "$(host_os)" != "linux" ]; then
    error "Flutter Linux desktop builds must be run on Linux."
    exit 1
  fi
  ensure_flutter
  "$SCRIPT_DIR/build_ffi.sh" linux
  (cd "$FRONTEND_DIR" && flutter build linux --dart-define=APP_VARIANT=native)
}

build_macos() {
  if [ "$(host_os)" != "macos" ]; then
    error "Flutter macOS desktop builds must be run on macOS."
    exit 1
  fi
  ensure_flutter
  if [ -n "${APPLE_TEAM_ID:-}" ]; then
    # Flutter hands FLUTTER_XCODE_<SETTING> to Xcode. Notarization needs the
    # hardened runtime, a signed time and no debugging entitlement. An ad-hoc
    # build gets none of this: with the hardened runtime it could not load the
    # engine.
    info "Signing with the Developer ID of team $APPLE_TEAM_ID"
    export FLUTTER_XCODE_DEVELOPMENT_TEAM="$APPLE_TEAM_ID"
    export FLUTTER_XCODE_CODE_SIGN_STYLE=Manual
    export FLUTTER_XCODE_CODE_SIGN_IDENTITY="Developer ID Application"
    export FLUTTER_XCODE_CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
    export FLUTTER_XCODE_ENABLE_HARDENED_RUNTIME=YES
    export FLUTTER_XCODE_OTHER_CODE_SIGN_FLAGS=--timestamp
  fi
  "$SCRIPT_DIR/build_ffi.sh" macos
  (cd "$FRONTEND_DIR" && flutter build macos --dart-define=APP_VARIANT=native)
}

build_windows() {
  if [ "$(host_os)" != "windows" ]; then
    error "Flutter Windows desktop builds must be run on Windows."
    exit 1
  fi
  ensure_flutter
  "$SCRIPT_DIR/build_ffi.sh" windows
  (cd "$FRONTEND_DIR" && flutter build windows --dart-define=APP_VARIANT=native)
}

# Flutter generates one GeneratedPluginRegistrant per project. After a debug
# build it can still reference dev-only test plugins that are not on the release
# classpath, and release builds fail with "package ... does not exist".
# Deleting the generated file makes the release build regenerate a registrant
# without dev-only plugins.
scrub_android_plugin_registrant() {
  rm -f "$FRONTEND_DIR/android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java"
}

build_android_apk() {
  ensure_flutter
  "$SCRIPT_DIR/build_ffi.sh" android
  scrub_android_plugin_registrant
  (cd "$FRONTEND_DIR" && flutter build apk --dart-define=APP_VARIANT=native)
}

build_android_appbundle() {
  ensure_flutter
  "$SCRIPT_DIR/build_ffi.sh" android
  scrub_android_plugin_registrant
  (cd "$FRONTEND_DIR" && flutter build appbundle --dart-define=APP_VARIANT=native)
}

build_ios() {
  if [ "$(host_os)" != "macos" ]; then
    error "Flutter iOS builds must be run on macOS."
    exit 1
  fi
  ensure_flutter
  "$SCRIPT_DIR/build_ios_ffi.sh"
  drop_dev_plugins
  if [ -n "${APPLE_TEAM_ID:-}" ]; then
    info "Signing for the App Store with team $APPLE_TEAM_ID"
    export FLUTTER_XCODE_DEVELOPMENT_TEAM="$APPLE_TEAM_ID"
    (cd "$FRONTEND_DIR" && flutter build ipa --dart-define=APP_VARIANT=native)
  else
    (cd "$FRONTEND_DIR" && flutter build ios --dart-define=APP_VARIANT=native --no-codesign)
  fi
}

# Flutter leaves the plugins of dev_dependencies out of a release for Android, but
# not for Apple (flutter/flutter#163874). The test server brings a photo picker and
# a camera check, and App Store Connect refuses an app with those that does not say
# why it needs them. So they leave pubspec.yaml for the time of the build.
drop_dev_plugins() {
  local files=(pubspec.yaml pubspec.lock ios/Podfile.lock ios/Runner.xcodeproj/project.pbxproj)
  SAVED_FILES="$(mktemp -d)"
  (cd "$FRONTEND_DIR" && tar -cf "$SAVED_FILES/files.tar" "${files[@]}")
  trap 'tar -xf "$SAVED_FILES/files.tar" -C "$FRONTEND_DIR" && (cd "$FRONTEND_DIR" && flutter pub get >/dev/null)' EXIT
  (
    cd "$FRONTEND_DIR"
    sed -i '' -e '/^  appium_flutter_server:/d' -e '/^  integration_test:/{N;d;}' pubspec.yaml
    flutter pub get
    if grep -q '"dev_dependency":true' .flutter-plugins-dependencies; then
      error "A plugin that only tests need is still in the app. Add it to drop_dev_plugins."
      exit 1
    fi
  )
}

TARGET="${1:-help}"

case "$TARGET" in
  web-standalone)
    build_web_standalone
    ;;
  web-embedded)
    build_web_embedded
    ;;
  web-embedded-server)
    build_web_embedded
    build_server
    ;;
  server)
    build_server
    ;;
  linux)
    build_linux
    ;;
  macos)
    build_macos
    ;;
  windows)
    build_windows
    ;;
  android-apk)
    build_android_apk
    ;;
  android-appbundle)
    build_android_appbundle
    ;;
  ios)
    build_ios
    ;;
  all-web)
    build_web_standalone
    build_web_embedded
    build_server
    ;;
  help|--help|-h)
    cat <<'EOF'
Usage: ./build_variants.sh <target>

Targets:
  web-standalone      Build the standalone Flutter web client
  web-embedded        Build the embedded Flutter web client and copy assets into the Go server
  web-embedded-server Build the embedded Flutter web client, copy assets, then build the Go server
  server              Build the Go sync server with whatever embedded assets are present
  linux               Build the native Linux desktop app
  macos               Build the native macOS desktop app
  windows             Build the native Windows desktop app
  android-apk         Build the native Android APK
  android-appbundle   Build the native Android App Bundle
  ios                 Build the native iOS app without codesigning, or the App
                      Store package with APPLE_TEAM_ID
  all-web             Build standalone web, embedded web, and the Go server

Environment:
  APPLE_TEAM_ID       macos: sign with this team's Developer ID, ready to
                      notarize. ios: sign for the App Store (docs/signing.md)
  Copy go/.env.server.example to your deployment environment and set
  JWT_SECRET, DATA_ENCRYPTION_KEY, and any server-managed OAuth app credentials.
EOF
    ;;
  *)
    error "Unknown target '$TARGET'. Run ./build_variants.sh help"
    exit 1
    ;;
esac

info "Done."