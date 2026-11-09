# Platform E2E verification

Run from the repository root unless noted. Regenerate **everything** first:

```bash
./regen_all.sh
```

FFI libraries and codegen are generated and intentionally **not committed**
(FFI is hundreds of MB). Re-run this after any Go FFI, Wasm, Drift, Freezed,
Riverpod, or JSON change and before analyze/tests/platform builds.

## Android

```bash
./build_ffi.sh android
cd frontend
flutter test integration_test/local_repository_journey_test.dart -d emulator-5554
flutter build apk --release --split-per-abi
```

`build_ffi.sh android` needs an Android NDK (`ANDROID_NDK_HOME` or the SDK's
`ndk/` directory). It produces arm64-v8a, armeabi-v7a, x86_64 and x86 `.so`
files in `frontend/android/app/src/main/jniLibs/`.

Verified in this workspace:

- emulator `spike_api34` (x86_64)
- vault creation → local repository creation through real Go restic FFI →
  repository detail → Backup/Restore/Settings
- release APKs: arm64-v8a 98.8 MB, armeabi-v7a 93.7 MB, x86_64 106.6 MB
- `librestic_ffi.so` present in the APK; the arm64 release APK installs and launches on the emulator

## iOS Simulator

```bash
./build_ios_ffi.sh
cd frontend
flutter test integration_test/smoke_test.dart -d <simulator-udid>
flutter test integration_test/local_repository_journey_test.dart -d <simulator-udid>
flutter build ios --release --no-codesign
```

`build_ios_ffi.sh` builds **static** Go archives (not dylibs) and
`ios/Runner/FFI.xcconfig` force-loads them. The loader uses
`DynamicLibrary.process()` on iOS. The release app contains the `Rclone*`
symbols; the device build is 105 MB.

### Known iOS toolchain issue

`storj.io/common/internal/hmacsha512` references
`internal/cpu.sysctlEnabled` without an `!ios` build constraint, while Go's iOS
`internal/cpu` does not define it. `go/cmd/ffi/ios_cpu_stub.go` supplies the
iOS-only shim (returns false; iOS doesn't expose that macOS sysctl probe).
`-lresolv` is linked in `FFI.xcconfig` for `res_9_*`.

Verified: simulator vault creation, real local repository creation, snapshot
detail, and all primary destinations.

Passkeys on physical iOS devices additionally require a signed build, the
Associated Domains entitlement (`webcredentials:<RP domain>`), and an AASA file.
The simulator run above uses the password vault path.

## macOS desktop

```bash
./build_ffi.sh macos
cd frontend
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/local_repository_journey_test.dart -d macos
```

Verified: fresh vault → real local repository → detail → Backup/Restore/Settings.
The embedded `librestic_ffi.dylib` is copied and signed by the **Embed FFI**
Xcode phase (`macos/copy_ffi.sh`) before app signing. Both debug and ad-hoc
release builds pass `codesign --verify --deep --strict`; `flutter run -d macos`
launches. Distribution signing needs an Apple certificate/team; see
[Code Signing](signing.md). This is the only desktop OS available in this
workspace; Linux/Windows were not run.

## Web

```bash
cd frontend
flutter build web --release
python3 -m http.server 8093 --bind 127.0.0.1 --directory build/web
```

Open `http://localhost:8093/` (not `127.0.0.1`, because WebAuthn RP IDs cannot be
IP addresses).

Verified with Chrome/Helium + a CDP virtual authenticator (`hasPrf: true`):

1. vault create screen → **Use a passkey instead**
2. passkey registration + PRF assertion
3. passkey-only vault created
4. page reload → **Use passkey** → vault unlocked

Web has no local filesystem repository; the UI intentionally disables “This
Mac” and offers remote/cloud backends. That is a product constraint, not an FFI
failure.

## Native passkey prerequisites

See [Passkeys](passkeys/README.md). Web is verified end-to-end. Native passkeys
need a signed release and hosted AASA/assetlinks for the RP domain; unsigned
debug macOS builds cannot use the entitlement.
