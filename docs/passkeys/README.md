# Passkey setup

A passkey or a security key is a second step when a person signs in to their
Syncter account (WebAuthn). With the PRF extension it also opens the locked
account keys. The routes and limits are in [Sync Server](../sync-server.md).

## Status

| Platform | Status |
|---|---|
| Web | Works with the browser's own WebAuthn prompt |
| Android 9 and newer | The system's prompt. It works once the domain below names the app, and only in an app signed with the release key |
| iOS 16 and newer | The system's prompt. It works in an app signed by Syncter's Apple team: see [Code signing](../signing.md). Opening the account keys needs iOS 18 |
| macOS | The system's prompt, in an app signed by Syncter's Apple team. Opening the account keys needs macOS 15. Otherwise the page below |
| Windows | The system's prompt, on a Windows 11 that is up to date (`webauthn.dll` with API version 6). Otherwise the page below |
| Linux | The app's own PIN and touch prompt for a USB security key that is plugged in. Otherwise the page below |

The web prompt is in
[`passkey_platform_web.dart`](../../frontend/lib/src/features/account/data/passkey_platform_web.dart).
Passkeys require a secure context: HTTPS or `http://localhost`.

Phones and the Mac use [`passkey_platform_system.dart`](../../frontend/lib/src/features/account/data/passkey_platform_system.dart)
over the channel `org.syncter/passkeys`, with `PasskeyChannel.kt` (Credential
Manager) and `PasskeyChannel.swift` (AuthenticationServices). There is no plugin
in between: the ones that exist take one PRF salt for each request, and an unlock
sends one for each passkey.

Windows uses [`passkey_platform_windows.dart`](../../frontend/lib/src/features/account/data/passkey_platform_windows.dart),
which calls `webauthn.dll` as browsers do. It works with any server and in any build.
No file on the domain is needed. Windows opens the account keys only if it gives the
key output for that passkey.

Linux has no passkey prompt for apps. For a USB security key,
[`passkey_platform_linux.dart`](../../frontend/lib/src/features/account/data/passkey_platform_linux.dart)
calls `libfido2.so.1`, and the app asks for the PIN and the touch. It works with any
server. The packages recommend libfido2 but do not need it. A key that has a PIN always
asks for it: such a key gives another output without the PIN, and browsers ask too.

Without a key that fits, Linux uses [`passkey_platform_browser.dart`](../../frontend/lib/src/features/account/data/passkey_platform_browser.dart)
with the server's page [`passkey_page.html`](../../go/cmd/server/passkey_page.html):

1. The app listens on `127.0.0.1` and opens an address there in the default browser. It
   works once and leads to `<server>/passkey#<request>`. A command line shows only the
   short address, and a browser does not send what is behind the `#`.
2. The page asks for a click and shows the browser's passkey prompt.
3. The answer goes to the app's address, encrypted with a key that the app made for
   this request. It can hold the PRF output, and a browser keeps addresses in its
   history.

The Mac app does the same with a self-hosted server, in a build without the Associated
Domains line, and after its own prompt closed without a passkey. So does Windows when it
is too old, and after its prompt closed without a passkey.

The page is on the server, so a self-hosted server needs a version that has it.

While the domain does not name the app, the prompt answers
`passkey_app_not_linked`, and the app says so. The password and the other second
steps keep working.

## Relying-party domain

The server sends the RP ID with each request: the host of
`SYNC_SERVER_PUBLIC_URL`, or `WEBAUTHN_RP_ID`. It must be a domain, not an IP
address. `WEBAUTHN_ORIGINS` adds origins.

A browser answers with the address of the page. An iPhone, a Mac and Windows answer
with `https://<RP ID>`, which the server always allows. Android answers with
the hash of the app's signing certificate:

```
WEBAUTHN_ORIGINS=android:apk-key-hash:<hash>
```

The released app has the hash
`y52DK8P280T9r6ZlN3NMCXfinh1I5JQ_SlZFkNCro7o`.
For your own build, take the certificate's SHA-256 bytes and write them as
base64url without `=`.

A passkey belongs to one RP ID. Changing `WEBAUTHN_RP_ID` on a running server makes
every passkey that people already have useless.

For native builds the same domain must serve:

- `https://<domain>/.well-known/apple-app-site-association` for Apple
- `https://<domain>/.well-known/assetlinks.json` for Android

`syncter.com` serves both files from `site/public/.well-known/`. Examples for
your own domain are in `deploy/selfhost/well-known/`. Replace the Team ID,
bundle/package name, and signing-certificate SHA-256.

## Apple

The default `Release.entitlements` and the debug entitlements omit Associated
Domains, so ad-hoc builds need no Apple certificate. `macos/Runner/ReleasePasskeys.entitlements`
adds `webcredentials:<RP domain>`; it needs an Apple certificate, an App ID with the
Associated Domains capability and a profile. An iPhone build always takes
`ios/Runner/Runner.entitlements`, with the same line. See [Code signing](../signing.md).

An Apple app accepts passkeys only for the domains in its entitlement. Syncter's
own app names `syncter.com`, so it has no passkeys with a self-hosted server. For
that, build the app with your own domain. On a Mac the browser takes over.

## What is encrypted

- An assertion with the same salt returns the same PRF output.
- The engine derives a key from that output and seals the account keys with it.
- The server keeps the sealed copy, the salt and the public key. The passkey's
  private key and the PRF output never reach it.
