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

### Release outside the App Store

A Mac opens a downloaded app without a warning only when Apple has notarized it.
That needs an Apple Developer account and a "Developer ID Application"
certificate in the keychain of the build machine.

```bash
APPLE_TEAM_ID=<team ID> ./build_variants.sh macos
app=frontend/build/macos/Build/Products/Release/Syncter.app
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" Syncter.zip
xcrun notarytool submit Syncter.zip --keychain-profile <profile> --wait
xcrun stapler staple "$app"
```

`xcrun notarytool store-credentials <profile>` saves the login once. With
`APPLE_TEAM_ID` the build signs with that certificate, turns on the hardened
runtime, asks Apple for a signed time and leaves the debugging entitlement out.
Without it the app is ad-hoc signed and has no hardened runtime, because it
could not load the ad-hoc signed engine with it. These steps are not tested yet:
there is no certificate.

The App Store needs more. It refuses a program inside the app without its own
sandbox entitlement, and the `syncter` CLI in `Contents/Helpers` has none.

### Passkey release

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

## Passkey association files

Native passkeys for Apple and Android use the relying-party domain
`syncter.com` (the Syncter password works on every platform). The apps are
switched to that domain, but the two association files are **not** published
yet and must not contain made-up values. Native passkeys stay off on Apple and
Android until both files are published at `https://syncter.com` with these
shapes.

### Apple: `site/public/.well-known/apple-app-site-association`

```json
{
  "webcredentials": {
    "apps": [
      "<APPLE_TEAM_ID>.org.syncter.app"
    ]
  }
}
```

`<APPLE_TEAM_ID>` is the missing Apple Developer Team ID. The user has no
Apple Developer account yet. Replace the placeholder with the real team ID,
keep the file at that path with no `.json` suffix and serve it as
`application/json`. The signed Apple build also needs the Associated Domains
capability with `webcredentials:syncter.com`
(`macos/Runner/ReleasePasskeys.entitlements` already carries that value; use
it for a passkey-signed macOS release).

### Android: `site/public/.well-known/assetlinks.json`

```json
[
  {
    "relation": [
      "delegate_permission/common.handle_all_urls",
      "delegate_permission/common.get_login_creds"
    ],
    "target": {
      "namespace": "android_app",
      "package_name": "org.syncter.app",
      "sha256_cert_fingerprints": [
        "<ANDROID_RELEASE_KEY_SHA256>"
      ]
    }
  }
]
```

`<ANDROID_RELEASE_KEY_SHA256>` is the missing SHA-256 fingerprint of the
release signing certificate (for example from
`apksigner verify --print-certs <apk>`). The debug key is not a substitute.

Do not publish placeholders. Passkeys on Apple and Android stay off until both
values are known and both files are live for `syncter.com`.
