# Passkey setup

Syncter supports passkey **vault unlock** using WebAuthn + the PRF extension.
The passkey and PRF secret never leave the platform authenticator; the PRF
output wraps the local vault key.

## Status

| Platform | Status |
|---|---|
| Web | **Verified** end-to-end with Chrome virtual authenticator (PRF): create vault → reload → Use passkey → unlock |
| macOS/iOS | Code path implemented; requires release signing + Associated Domains + AASA |
| Android | Code path implemented; requires assetlinks + a Play-signed build |

`frontend/web/passkeys.js` is the self-hosted passkey JS bundle (from the
`passkeys` package example). The web build does not call a CDN.

## Relying-party domain

The RP ID must be a domain, not an IP address. For web it defaults to the
current host (`localhost` in development). For native builds set:

```bash
flutter build macos --release --dart-define=PASSKEY_RP_ID=sync.example.com
```

The same domain must serve:

- `https://<domain>/.well-known/apple-app-site-association` for Apple
- `https://<domain>/.well-known/assetlinks.json` for Android

Examples are in `deploy/selfhost/well-known/`. Replace the Team ID, bundle/package
name, and signing-certificate SHA-256.

## Apple

- The default `Release.entitlements` omits Associated Domains so ad-hoc
  releases build without an Apple certificate. For a signed passkey release,
  switch `CODE_SIGN_ENTITLEMENTS` to `Runner/ReleasePasskeys.entitlements`,
  change its `webcredentials:` value to your RP domain, and sign with an Apple
  Development certificate/team.
- Debug entitlements also omit Associated Domains. Native passkeys require a
  signed build; the web passkey path is the verified one in this workspace.
- The App ID must have the Associated Domains capability.
- macOS deployment target is 13.5+ (required by the passkeys plugin).

## Android

- Add the Digital Asset Links file at the RP domain.
- The package uses Credential Manager; test on a device with a Google account
  and screen lock, or a Play-signed internal build.
- The release APK builds; an emulator without a configured credential provider
  may report “no create option”.

## Web

`web/passkeys.js` is loaded before `flutter_bootstrap.js`. Passkeys require a
secure context: HTTPS or `http://localhost`.

## What is encrypted

- Registration returns a PRF salt and credential ID.
- An assertion with the same salt returns the stable PRF output.
- HKDF-SHA256 derives a vault wrapping key from that output.
- The vault key is AES-256-GCM-wrapped in the vault record.
- The passkey private key and PRF output are never uploaded.

Losing the passkey and the recovery code means the vault cannot be recovered.
Add a recovery code during passkey setup if that risk matters.
