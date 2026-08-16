# Cross-platform integration matrix

The shared Flutter journey lives in `frontend/integration_test/support/platform_journey.dart`.
It signs up against the real sync server and verifies the authenticated
repository shell on every supported platform. The platform files are explicit
entrypoints so CI can select a target without relying on runtime platform
branching:

| Platform | Entrypoint | Runner |
| --- | --- | --- |
| Chrome/web | `integration_test/web_test.dart` | `tool/run_platform_integration.sh --platform web` |
| Linux | `integration_test/linux_test.dart` | `tool/run_platform_integration.sh --platform linux` |
| Android | `integration_test/android_test.dart` | `tool/run_platform_integration.sh --platform android --device <id>` |
| iOS | `integration_test/ios_test.dart` | `tool/run_platform_integration.sh --platform ios --device <id>` |
| macOS | `integration_test/macos_test.dart` | `tool/run_platform_integration.sh --platform macos` |
| Windows | `integration_test/windows_test.dart` | `tool/run_platform_integration.sh --platform windows` |

The default `smoke` scenario uses the real sync server, not a provider fake.
Use `--scenario target` to create a real S3 repository. The runner passes the
server and target endpoints through dart-defines, builds the native FFI or web
WASM transport when needed, and can start the Docker target stack:

```bash
./tool/run_platform_integration.sh \
  --platform linux --scenario target --start-targets
./tool/run_platform_integration.sh \
  --platform web --scenario smoke --start-targets
```

The runner manages ChromeDriver for web, configures Android `adb reverse`
routes, and uses an isolated Linux profile. Failed journeys emit an
`[IntegrationDiagnostics]` record containing the failure, stack trace, and a
snapshot of visible UI text. Android/web runs also attach a screenshot when
the platform supports it; screenshot capture being unavailable is logged and
does not hide the original failure. `[IntegrationTrace]` entries identify the
last tap or field interaction without printing entered values or credentials.
Framework exceptions and the app's authentication, connection, and repository
error surfaces fail the wait immediately rather than degrading into a timeout.

SFTP, SMB, WebDAV, and browser OAuth consent/denial remain provider-specific
Patrol journeys because they require native browser/deep-link orchestration.
They share the same app test keys and real Docker targets. A skipped target
scenario is explicit: it means the runner was invoked without `--scenario
target` or that the platform lacks the repository transport, never that a
fake repository operation passed.

The generic `platform_matrix_test.dart` is useful for local diagnostics. CI
should prefer the named entrypoints so the platform is part of the command and
cannot be accidentally changed by the selected device.
