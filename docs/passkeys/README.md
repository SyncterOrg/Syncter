# Passkey setup

A passkey or a security key is a second step when a person signs in to their
Syncter account (WebAuthn). With the PRF extension it also opens the locked
account keys. The routes and limits are in [Sync Server](../sync-server.md).

## Status

| Platform | Status |
|---|---|
| Web | Works with the browser's own WebAuthn prompt |
| macOS, iOS, Android, Windows, Linux | Not offered: these builds have no passkey prompt (`UnsupportedPasskeyPlatform`) |

The web prompt is in
[`passkey_platform_web.dart`](../../frontend/lib/src/features/account/data/passkey_platform_web.dart).
Passkeys require a secure context: HTTPS or `http://localhost`.

## Relying-party domain

The server sends the RP ID with each request: the host of
`SYNC_SERVER_PUBLIC_URL`, or `WEBAUTHN_RP_ID`. It must be a domain, not an IP
address. `WEBAUTHN_ORIGINS` adds the origins of the apps.

For native builds the same domain must serve:

- `https://<domain>/.well-known/apple-app-site-association` for Apple
- `https://<domain>/.well-known/assetlinks.json` for Android

Examples are in `deploy/selfhost/well-known/`. Replace the Team ID, bundle/package
name, and signing-certificate SHA-256.

## Apple

The default `Release.entitlements` and the debug entitlements omit Associated
Domains, so ad-hoc builds need no Apple certificate. `Runner/ReleasePasskeys.entitlements`
adds `webcredentials:<RP domain>`; it needs an Apple certificate and an App ID
with the Associated Domains capability. See [Code signing](../signing.md).

## What is encrypted

- An assertion with the same salt returns the same PRF output.
- The engine derives a key from that output and seals the account keys with it.
- The server keeps the sealed copy, the salt and the public key. The passkey's
  private key and the PRF output never reach it.
