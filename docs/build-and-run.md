# Build And Run

## Toolchain baseline (verified 2026-12-15)

| Component | Version |
|---|---|
| Flutter | 3.50.4 stable (Dart 3.14.4), set in [`.flutter-version`](../.flutter-version) |
| Android Gradle Plugin | 9.3.1 |
| Gradle wrapper | 9.5.0 |
| Kotlin | 2.4.20 (AGP built-in Kotlin; no standalone `kotlin-android` plugin) |
| Java | 17 bytecode target, JDK 21 runtime (Homebrew OpenJDK) |
| Android SDK | 37.0.0 installed; app uses `compileSdk` 37, `targetSdk` 36 and `minSdk` 24 |
| Android NDK | whatever `flutter.ndkVersion` resolves to (27/28/30 are installed locally) |
| Xcode | 27.3 · macOS deployment target 13.5 · iOS deployment target 15.0 |

Accept the Android SDK licences once with `yes | flutter doctor --android-licenses`,
then check the setup with `flutter doctor`.

## Requirements

- the Flutter version in [`.flutter-version`](../.flutter-version), which CI
  reads too; `frontend/pubspec.yaml` refuses anything older than 3.50
- Go **1.26.12+** (the `go` module requires 1.26.12)
- platform toolchains for the targets you want to build
- Android NDK **and** the FFI artifacts for Android FFI builds

## Get the source

The Go module uses a restic fork that is a git submodule, so clone with it:

```bash
git clone --recurse-submodules https://github.com/SyncterOrg/Syncter.git
```

In a clone made without it, run `git submodule update --init` once. Without the
fork every Go build stops with a missing-directory error.

## Android

```bash
cd frontend
flutter pub get
flutter build apk --debug     # build/app/outputs/flutter-apk/app-debug.apk
flutter build apk --release   # build/app/outputs/flutter-apk/app-release.apk
```

Notes:
- `release` signs with the debug key (`android/app/build.gradle.kts`), so
  it is installable but not distribution-ready. Add a keystore before shipping.
- The Android FFI shared libraries (`librestic_ffi.so` per ABI) are gitignored build
  outputs. Run `./build_ffi.sh` (and place the outputs under
  `frontend/android/app/src/main/jniLibs/<abi>/`) before testing real backups on a
  device. The APK builds and launches without them; backup/restore calls fail.
- If a release build fails with `package ... does not exist` for a dev-only test
  plugin, delete the generated
  `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`
  and rebuild. It is a build artifact that can go stale between debug and release;
  `flutter clean` does not always remove it. `./build_variants.sh android-apk` and
  `android-appbundle` do this automatically.
- Notification permission is requested when the first backup is queued, not at
  launch.
- `appium_flutter_server` (dev dependency) pulls `permission_handler`, which
  requires `compileSdk = 37`. AGP 9.1's recommended maximum is 36, so
  `android.suppressUnsupportedCompileSdk=37` is set in `gradle.properties`.
  `targetSdk` follows Flutter (36).
- On first build after upgrading Flutter, the tool may auto-migrate
  `analysis_options.yaml`, `pubspec.lock`, and the macOS Xcode/Pod files. Commit
  what it changes.

## macOS FFI library

`./build_ffi.sh macos` builds a universal `go/librestic_ffi.dylib`, copies it to
`frontend/librestic_ffi.dylib`, and — if a Debug `.app` already exists — embeds
and ad-hoc signs it inside `Contents/MacOS`. A signed embedded dylib survives
subsequent Xcode builds; an unsigned one makes Xcode fail with
`code object is not signed at all`.

Rebuild the app after the dylib is embedded:

```bash
./build_ffi.sh macos
(cd frontend && flutter build macos --debug)
```

A Release or Profile build stops when the dylib or the `syncter` CLI is missing,
or when the CLI was built from another commit; run `./build_ffi.sh macos` again.
Signing with a Developer ID is described in [Signing](signing.md). Android needs the per-ABI `.so` files from `./build_ffi.sh android` in
`frontend/android/app/src/main/jniLibs/` before local repository creation works
on a device.

## Test automation

Native integration tests (Dart, recommended):

```bash
cd frontend
flutter test integration_test/smoke_test.dart -d emulator-5554   # Android
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/smoke_test.dart -d macos              # macOS
# Web needs chromedriver on :4444 and a Chrome binary:
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/smoke_test.dart -d web-server --web-port=8089 \
  --browser-name=chrome --chrome-binary="<chrome-path>"
```

Appium harnesses (black-box, mobile/Mac): see `docs/testing-strategy.md`.

## Dependencies

Direct Flutter dependencies stay at their latest resolvable releases. Those with
a limit:

- `sqlite3_flutter_libs` stays at **0.5.42**. Its “latest” is `0.6.0+eol`, a
  tombstone that points to the native assets of `package:sqlite3` 3.x.
- `custom_lint` 0.8.1 cannot run beside `riverpod_lint`, which uses the analyzer
  plugin API.
- `animations` stays at 2.x. Version 3 uses `material_ui`, and its pages find no
  `Material` in an app that still uses `package:flutter/material.dart`.

Regenerate all FFI/Wasm/codegen artifacts **before testing or building**:

```bash
./regen_all.sh
```

The script runs `flutter pub get`, builds the FFI library for the host, iOS static
archives on macOS, Android per-ABI `.so` files and the web files, then runs
`build_runner`. Without Xcode or an Android NDK it skips that platform and says so
at the end; in CI a missing tool is an error. See [Platform E2E](platform-e2e.md).

## Main build helper

From the repository root:

```bash
./build_variants.sh help
```

Common targets:

```bash
./build_variants.sh web-standalone
./build_variants.sh web-embedded-server
./build_variants.sh server
./build_variants.sh linux
./build_variants.sh android-apk
```

## FFI and Wasm artifacts

`./build_ffi.sh` is responsible for generating:

- native shared libraries such as `librestic_ffi.so` and `librestic_ffi.dylib`
- Windows `restic_ffi.dll`
- the `syncter` CLI that ships in the desktop apps
- the web Wasm module at `frontend/web/syncter_ffi.wasm`
- the Go `wasm_exec.js` runtime shim

For the web it also downloads the two files the web database needs,
`frontend/web/sqlite3.wasm` and `frontend/web/drift_worker.dart.js`. They must be
the releases that belong to `sqlite3` and `drift` in `frontend/pubspec.lock`. The
script knows their versions and SHA-256 hashes and stops when a version, a hash or
a download is wrong. After an upgrade of one of the packages, set the new version
and hash in `build_web`.

On Linux and Windows, `flutter build` copies the engine and the CLI into the app
([`frontend/cmake/check_engine.cmake`](../frontend/cmake/check_engine.cmake)). It
stops when the engine is missing, and in Release and Profile also when the CLI is
missing or was built from another commit.

The browser bootstrap script is [`frontend/web/syncter_wasm.js`](../frontend/web/syncter_wasm.js).

## Embedded web flow

`./build_variants.sh web-embedded-server` does three things:

1. builds the web client with `APP_VARIANT=web_embedded`
2. copies the generated web assets into [`go/cmd/server/embedded_web/`](../go/cmd/server/embedded_web)
3. builds the Go server binary

## Sync server configuration

The example server environment file is:

- [`deploy/selfhost/.env.example`](../deploy/selfhost/.env.example)

Important variables:

- `PORT`
- `JWT_SECRET`
- `DATA_ENCRYPTION_KEY`
- optional provider credentials for server-managed OAuth

## App identifiers


- Android application ID: `org.syncter.app`
- iOS bundle URL scheme: `syncter://oauth/callback`
- macOS bundle identifier: `org.syncter.app`
- Linux application ID: `org.syncter.app`
- Web app title: `Syncter — Private backup`
