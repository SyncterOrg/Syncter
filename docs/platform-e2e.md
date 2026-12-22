# Platform E2E verification

The app has three tabs: **Files**, **Backup** and **Settings**. On phones the
tabs sit in the floating bar (`frontend/lib/src/core/widgets/three_tab_shell.dart`);
on desktop (760 px and wider) they sit in the left rail. A new install starts
at first run, not at the tabs: `Set up your first backup.`, then the chosen
setup flow, then steps 2 and 3 of the backup plan (native only), then the
**Backup** tab. On later launches the shell opens on **Backup** when the
selected location has no version, otherwise on **Files**.

The integration journeys redirect the app's data folders to a fresh system
temp folder for the run (`frontend/integration_test/support/temp_app_data.dart`),
so a journey never reads or changes the real app data of the person running
it. The web build has no native app-data folder and uses the browser profile
of the test run.

Run from the repository root unless noted. Regenerate **everything** first:

```bash
./regen_all.sh
```

FFI libraries and codegen are generated and intentionally **not committed**
(FFI is hundreds of MB). Re-run this after any Go FFI, Wasm, Drift, Freezed,
Riverpod, or JSON change and before analyze/tests/platform builds.

## Shared integration entry points

The portable app journeys live in `frontend/integration_test/`:

- `smoke_test.dart` boots the real app on any Flutter target. Native builds
  tap `Set up` and stop at the setup surface; web checks the local door shows
  `Not available in the browser.` and `Connect` is present.
- `local_repository_journey_test.dart` creates a real local backup location,
  skips the backup plan, and checks the **Files**, **Backup** and **Settings**
  tabs, Backup detail, `Backup settings`, and back handling.
- `android_test.dart`, `ios_test.dart`, `macos_test.dart`, `linux_test.dart`,
  `windows_test.dart`, `web_test.dart` and `platform_matrix_test.dart` call the
  shared journey in `support/platform_journey.dart`. Each authenticates
  against a real sync server, and with `--scenario target` creates a backup
  location against an S3/MinIO target. On first run the journey walks `Set up`
  → `Create backup location` → `Skip for now` before signing in.
- `folder_share_e2e_test.dart` runs the folder archive encoder and opens
  `ShareFileScreen` with the ZIP bytes.
- `appium_test.dart`, `appium_mac_test.dart` and `appium_legacy_test.dart` are
  Appium entry points; see [Testing strategy](testing-strategy.md).

The shared runner is [`tool/run_platform_integration.sh`](../tool/run_platform_integration.sh):

```bash
./tool/run_platform_integration.sh --platform web --scenario smoke
./tool/run_platform_integration.sh --platform macos --scenario target --start-targets
./tool/run_platform_integration.sh --platform android --scenario smoke --device emulator-5554
```

It needs a running sync server at `--server-url` (default
`http://localhost:18080`) and `--device` for Android and iOS. For web it
starts ChromeDriver on port 4444, or uses one already there. `--scenario
target` also needs the Docker target stack (`--start-targets`) and MinIO at
`--s3-url` (default `http://localhost:19000`). See
[Target-backed testing](target-backed-testing.md).

## Android

```bash
./build_ffi.sh android
cd frontend
flutter test integration_test/local_repository_journey_test.dart -d emulator-5554
flutter test integration_test/smoke_test.dart -d emulator-5554
flutter build apk --release --split-per-abi
```

`build_ffi.sh android` needs an Android NDK (`ANDROID_NDK_HOME` or the SDK's
`ndk/` directory). It produces arm64-v8a, armeabi-v7a, x86_64 and x86 `.so`
files in `frontend/android/app/src/main/jniLibs/`.

The local repository journey opens `Set up your first backup.` → `Set up` →
`Create backup location` → `What should we back up?` → `Skip for now` →
**Files** (`No files yet`) → **Settings** → **Backup** → backup detail →
`Backup settings` → **Files** → **Backup** → system back to the Backup root.
The Backup tab has no versions yet, so Files shows `No files yet` with
`Go to Backup`.

Verified in an earlier workspace run on emulator `spike_api34` (x86_64):
vault creation, local backup location creation through the real Go restic
FFI, backup detail, and the three tabs. `librestic_ffi.so` is present in the
built APK. Re-check the APK sizes from the current build output; do not rely on
numbers from older builds.

## iOS Simulator

```bash
./build_ios_ffi.sh
cd frontend
flutter test integration_test/smoke_test.dart -d <simulator-udid>
flutter test integration_test/local_repository_journey_test.dart -d <simulator-udid>
flutter build ios --release --no-codesign
```

`build_ios_ffi.sh` builds **static** Go archives (not dylibs) and
`frontend/ios/Runner/FFI.xcconfig` force-loads them. The loader uses
`DynamicLibrary.process()` on iOS.

`integration_test/ios_test.dart` is the sync-server journey entry point; run
it through `tool/run_platform_integration.sh --platform ios --device <udid>`
after starting the sync server.

### Known iOS toolchain issue

`storj.io/common/internal/hmacsha512` references
`internal/cpu.sysctlEnabled` without an `!ios` build constraint, while Go's iOS
`internal/cpu` does not define it. `go/cmd/ffi/ios_cpu_stub.go` supplies the
iOS-only shim (returns false; iOS doesn't expose that macOS sysctl probe).
`-lresolv` is linked in `FFI.xcconfig` for `res_9_*`.

Verified in an earlier run: simulator vault creation, real local backup
location creation, snapshot detail, and the three tabs.

Passkeys on physical iOS devices additionally require a signed build, the
Associated Domains entitlement (`webcredentials:<RP domain>`), and an AASA
file. The simulator run above uses the password vault path.

## macOS desktop

```bash
./build_ffi.sh macos
cd frontend
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/local_repository_journey_test.dart -d macos
```

`test_driver/integration_test.dart` is the Flutter integration test driver.
`flutter test integration_test/smoke_test.dart -d macos` also runs the portable
smoke journey. `integration_test/macos_test.dart` is the sync-server journey
entry point; run it through `tool/run_platform_integration.sh --platform macos`.

Verified in an earlier run: fresh vault → local backup location → backup
detail → **Files** / **Backup** / **Settings**. The embedded
`librestic_ffi.dylib` is copied and signed by the **Embed FFI** Xcode phase
(`macos/copy_ffi.sh`) before app signing. Both debug and ad-hoc release builds
pass `codesign --verify --deep --strict`; `flutter run -d macos` launches.
Distribution signing needs an Apple certificate/team; see
[Code Signing](signing.md).

`tool/ui-evidence.sh` builds the macOS debug app, opens it through
`agent-device`, and captures the first screen in `artifacts/ui/`.

## Web

```bash
./build_ffi.sh web
cd frontend
flutter build web --release
python3 -m http.server 8093 --bind 127.0.0.1 --directory build/web
```

Open `http://localhost:8093/` (not `127.0.0.1`, because WebAuthn RP IDs cannot be
IP addresses).

Verified in an earlier run with Chrome/Helium and a CDP virtual authenticator
(`hasPrf: true`):

1. `Create your Syncter password` → **Use a passkey instead**
2. passkey registration and PRF assertion
3. passkey-only vault created
4. page reload → **Use passkey** → vault unlocked

Web has no local filesystem backup location. The Welcome screen disables the
device door with `Not available in the browser.` and offers the cloud door and
`Connect an existing backup`. The sync-server web journey is
`tool/run_platform_integration.sh --platform web --scenario smoke`.

The web build keeps the Screen tone first-frame loader in
`frontend/web/index.html` until `flutter_bootstrap.js` sees Flutter paint its
first frame. `index.html` follows the system light/dark preference;
`manifest.json` sets black background and theme colours.

## Native passkey prerequisites

See [Passkeys](passkeys/README.md). Web is verified end-to-end. Native passkeys
need a signed release and hosted AASA/assetlinks for the RP domain; unsigned
debug macOS builds cannot use the entitlement.
