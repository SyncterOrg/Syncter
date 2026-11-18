# Target-backed integration testing

Syncter has two complementary test layers:

- `go/tests/integration` talks to real storage servers started by Docker
  (MinIO/S3, OpenSSH/SFTP, Samba/SMB, WebDAV and rest-server) and to the
  real HTTP sync server.
- `frontend/integration_test` drives the actual Flutter application through
  Flutter's native `integration_test` runner (Android, iOS, web, macOS, Linux,
  Windows). The portable smoke journey is `integration_test/smoke_test.dart`;
  server-backed journeys use the platform entry points.
  Appium cross-check harnesses live in the same directory
  (`appium_test.dart`, `appium_legacy_test.dart`, `appium_mac_test.dart`) and are
  compared in `docs/testing-strategy.md`.

The default OAuth path is deterministic but still HTTP-realistic. The
`go/tests/oauthmock` server renders a consent page, performs a browser-style
redirect, validates PKCE S256 and client/redirect binding, issues one-time
authorization codes, rotates refresh tokens, and exposes provider-shaped
folder list/create APIs for Google Drive, OneDrive and Dropbox. It is a test
identity provider, not a production cloud emulator.

The Docker harness uses Chainguard’s MinIO build because upstream no longer publishes images.

## Common commands

From the repository root:

```bash
# Real storage adapters and OAuth broker flow (starts the target stack first)
./tool/run_target_tests.sh

# Actual app smoke/target journey on the available platforms
./tool/run_platform_integration.sh --platform web --scenario smoke
./tool/run_platform_integration.sh --platform linux --scenario target --start-targets
./tool/run_platform_integration.sh --platform android --scenario target --device emulator-5554 --start-targets
```

`run_platform_integration.sh` accepts `web`, `linux`, `android`, `ios`,
`macos`, and `windows` so CI or a developer workstation can select its
available target. The target-backed journey uses MinIO/S3 because it is
portable across those Flutter runtimes; Patrol owns the provider-specific
SFTP, SMB, WebDAV, and OAuth journeys on a native device.

The Android Patrol runner requires an Android device/emulator and Java 17.
The Linux runner requires the Linux desktop embedding and the generated FFI
library. The web runner uses Chrome and the browser-safe repository transport.

## Failure observability

Shared Flutter journeys emit `[IntegrationTrace]` before each tap or field
entry and `[IntegrationDiagnostics]` on failure. The diagnostic record carries
the original error and stack plus the text visible on screen; entered values
are never logged. Framework exceptions and the app's authentication,
connection, and repository errors are promoted immediately instead of being
reported later as an unrelated timeout. Supported `integration_test` targets
also attach a failure screenshot to the machine-readable report data.

Patrol journeys emit the equivalent `[PatrolDiagnostics]` record around the
complete actual-app/native-browser flow. If the Android runner fails, it saves
the device screenshot and a bounded logcat excerpt under
`frontend/build/integration-artifacts/` before target cleanup. Patrol's HTML
instrumentation report remains under `frontend/build/app/reports/androidTests/`.

## OAuth modes

The mock OAuth suite is the default and must remain the CI gate. It tests the
flow boundaries that the app owns without requiring a personal account:

1. signup and OAuth start through the real sync-server HTTP API;
2. consent approve and denial redirects preserve `state`;
3. callback exchange validates the server-held PKCE verifier;
4. provider folder list/create uses an issued bearer token;
5. refresh rotates the token and rejects replay of the old token;
6. authorization codes are one-time and expired/unissued access tokens fail.

Real provider credentials are opt-in only. Use a dedicated test account,
least-privilege app registration, no production repository, and a disposable
folder. The optional Patrol test reads a local, ignored JSON file supplied by
`--real-oauth`; it is intentionally excluded from the default runner because
real consent pages, MFA, rate limits, and account policy are not deterministic.
Never commit that file or print its access/refresh tokens.

## Architecture invariant under test

The setup controllers depend on one `CloudFolderRepository` interface. Google
Drive, OneDrive and Dropbox adapters translate their API-specific list/create
requests into immutable `CloudFolder` values. A value has separate `id`,
`name`, and provider-neutral `path` fields: opaque API IDs are used only by an
adapter, while rclone repository locations use `path`. `CloudFolder.joinPath`
is the single normalization rule used by setup flows.

This separation makes the tests meaningful: API contract failures are caught
in adapter tests, browser/OAuth failures in the mock flow, and actual remote
repository failures against Docker targets instead of hand-written fakes.
