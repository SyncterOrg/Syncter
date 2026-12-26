# Code signing

## What a machine can sign

`security find-identity -v -p codesigning` lists the signing identities of a
Mac. With **0 valid identities** it can make **ad-hoc** signatures only, which is
enough to build and run Syncter. Distribution and App Store signatures need an
Apple Developer account.

## macOS

The Go FFI dylib must be embedded and signed before Xcode signs the app.
Otherwise the build says:

```
Syncter.app: code object is not signed at all
In subcomponent: .../librestic_ffi.dylib
```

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
the project has no certificate.

The App Store needs more. It refuses a program inside the app without its own
sandbox entitlement, and the `syncter` CLI in `Contents/Helpers` has none.

### Passkey release

- Default `macos/Runner/Release.entitlements` deliberately omits Associated
  Domains so ad-hoc release builds work without a certificate.
- For a signed passkey release, use
  `macos/Runner/ReleasePasskeys.entitlements` as `CODE_SIGN_ENTITLEMENTS` (it
  adds `webcredentials:<RP domain>`), set a Development Team, and sign with an
  Apple Development certificate.
- The project has no such certificate or team yet, so no distribution-signed
  release exists.

## iOS

- `flutter build ios --release --no-codesign` succeeds (105 MB).
- Physical-device installation requires an Apple Team, bundle identifier,
  provisioning profile, and signing.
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

Desktop signing is not tested.

## Passkey association files

Passkeys in the phone apps use the relying-party domain `syncter.com` (the Syncter
password works on every platform). Two files on that domain name the apps. They must
not contain made-up values.

| File | State |
|---|---|
| Android: `assetlinks.json` | In `site/public/.well-known/`, with the certificate of the release key. It counts after the site is deployed |
| Apple: `apple-app-site-association` | Not made: it needs an Apple Team ID |

The server also needs `WEBAUTHN_RP_ID=syncter.com` and, for Android, the
`WEBAUTHN_ORIGINS` value in [Passkey setup](passkeys/README.md).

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

`<APPLE_TEAM_ID>` is the Apple Developer Team ID. The project has no
Apple Developer account yet. Replace the placeholder with the real team ID,
keep the file at that path with no `.json` suffix and serve it as
`application/json`. The signed Apple build also needs the Associated Domains
capability with `webcredentials:syncter.com`
(`macos/Runner/ReleasePasskeys.entitlements` already carries that value; use
it for a passkey-signed macOS release, and `ios/Runner/ReleasePasskeys.entitlements`
for an iPhone release). Do not publish the file with a placeholder.

### Android: `site/public/.well-known/assetlinks.json`

It holds the SHA-256 of the release certificate, the one `release.yml` checks and
[packaging](../packaging/README.md) lists. After a new release key, change all
three, and `WEBAUTHN_ORIGINS` on the server. The debug key is not a substitute:
passkeys do not work in a debug build.

A build from a store that signs apps itself, such as Google Play, has another
certificate. Add its SHA-256 to the list, and its origin to `WEBAUTHN_ORIGINS`.
