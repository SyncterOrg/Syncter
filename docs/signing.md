# Code signing

## What this machine can sign

`security find-identity -v -p codesigning` reports **0 valid identities**. This
workspace can produce **ad-hoc** signatures only; it cannot produce
Apple-distribution or App Store signatures.

## macOS

Fixed problem: Xcode signed the app before the Go FFI dylib was embedded, and
the copied dylib was link-signed/unsigned, producing:

```
Syncter.app: code object is not signed at all
In subcomponent: .../librestic_ffi.dylib
```

Fix:

- `macos/copy_ffi.sh` copies `frontend/librestic_ffi.dylib` into the app bundle
  and signs it with Xcode's build identity (or `-` ad-hoc).
- The **Embed FFI** Run Script build phase in `macos/Runner.xcodeproj` runs
  before Xcode's final app signing.

Verified:

```bash
flutter build macos --debug
flutter build macos --release
codesign --verify --deep --strict --verbose=2 build/macos/Build/Products/Release/Syncter.app
```

Both are valid ad-hoc signatures; `flutter run -d macos` launches.

### Distribution / passkey release

- Default `macos/Runner/Release.entitlements` deliberately omits Associated
  Domains so ad-hoc release builds work without a certificate.
- For a signed passkey release, use
  `macos/Runner/ReleasePasskeys.entitlements` as `CODE_SIGN_ENTITLEMENTS` (it
  adds `webcredentials:<RP domain>`), set a Development Team, and sign with an
  Apple Development certificate.
- The machine has no such certificate/team, so a distribution-signed release
  was not produced here.

## iOS

- `flutter build ios --release --no-codesign` succeeds (105 MB).
- Physical-device installation requires an Apple Team, bundle identifier,
  provisioning profile, and signing. No valid identity is present here.
- Native passkeys also require the Associated Domains entitlement plus AASA.
- The Simulator build is signed/installed automatically by Xcode; E2E passed.

## Android

- `flutter build apk --release --split-per-abi` succeeds.
- Without a configured upload key, Flutter/Gradle signs release APKs with the
  **Android debug key** (current artifacts are debug-signed).
- Optional production signing:
  1. create an upload keystore;
  2. copy `frontend/android/key.properties.example` to
     `frontend/android/key.properties` and fill it in;
  3. rebuild; `build.gradle.kts` selects the `release` signing config.
- `key.properties`, `*.jks`, and `*.keystore` are git-ignored.
- Check: `apksigner verify --print-certs <apk>`.

The arm64 release APK contains `lib/arm64-v8a/librestic_ffi.so` and launches on
the emulator.

## Windows/Linux

Desktop signing was not tested; only macOS is available in this workspace.
