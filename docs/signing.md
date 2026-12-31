# Code signing

## What a machine can sign

`security find-identity -v -p codesigning` lists the signing identities of a
Mac. With **0 valid identities** it can make **ad-hoc** signatures only, which is
enough to build and run Syncter. Distribution and App Store signatures need an
Apple Developer account. Syncter's team is `9LCLYGBRUP`.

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
`release.yml` does that for each release, with the secrets that
[packaging](../packaging/README.md#keys) lists. A pull request from a fork has no
secrets, so its app stays ad-hoc signed. By hand it needs a "Developer ID
Application" certificate in the keychain of the Mac:

```bash
APPLE_TEAM_ID=9LCLYGBRUP ./build_variants.sh macos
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
could not load the ad-hoc signed engine with it.

The App Store needs more. It refuses a program inside the app without its own
sandbox entitlement, and the `syncter` CLI in `Contents/Helpers` has none.

### Passkey release

- Default `macos/Runner/Release.entitlements` deliberately omits Associated
  Domains so ad-hoc release builds work without a certificate.
- For a signed passkey release, use
  `macos/Runner/ReleasePasskeys.entitlements` as `CODE_SIGN_ENTITLEMENTS` (it
  adds `webcredentials:<RP domain>`), set a Development Team, and sign with an
  Apple Development certificate.
- `release.yml` does not use it: the Mac app has no passkey prompt yet.

## iOS

- `./build_variants.sh ios` makes an unsigned `Runner.app` for a check. With a team it
  makes the `.ipa` for the App Store: `APPLE_TEAM_ID=9LCLYGBRUP ./build_variants.sh ios`.
  It leaves out the plugins that only tests need, which a plain `flutter build ios`
  puts into the app.
- Physical-device installation requires an Apple Team, bundle identifier,
  provisioning profile, and signing.
- Each build claims `syncter.com` for passkeys and `api.syncter.com` for invite links
  (`Runner/Runner.entitlements`). Only Syncter's team can sign that for
  `org.syncter.app`. For your own build, change the bundle ID and both domains.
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
| Apple: `apple-app-site-association` | In the same folder, with Syncter's Team ID. It counts after the site is deployed |

The server also needs `WEBAUTHN_RP_ID=syncter.com` and, for Android, the
`WEBAUTHN_ORIGINS` value in [Passkey setup](passkeys/README.md).

### Apple: `site/public/.well-known/apple-app-site-association`

It names the app as `<Team ID>.<bundle ID>`, `9LCLYGBRUP.org.syncter.app`. The file
has no `.json` ending, so `_headers` says that it is `application/json`. The App ID
has the Associated Domains capability.

Invite links open the phone apps too. For them `api.syncter.com` names the same apps, in
`go/cmd/server/app_links.go`. A new key or team changes both places; a test compares them.

### Android: `site/public/.well-known/assetlinks.json`

It holds the SHA-256 of the release certificate, the one `release.yml` checks and
[packaging](../packaging/README.md) lists. After a new release key, change all
three, and `WEBAUTHN_ORIGINS` on the server. The debug key is not a substitute:
passkeys do not work in a debug build.

A build from a store that signs apps itself, such as Google Play, has another
certificate. Add its SHA-256 to the list, and its origin to `WEBAUTHN_ORIGINS`.
