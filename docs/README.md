# Syncter Docs

These docs describe the implementation that is currently in this repository.

## Start here

- [Architecture](./architecture.md): runtime variants, capability policy, repository session facade, and transport split
- [Build And Run](./build-and-run.md)
- [Sync Server](./sync-server.md)
- [Integration Test Plan](./integration-test-plan.md) — Docker-based backend integration tests (Phases 1–5 implemented, 6–7 planned)
- [Target-backed Testing](./target-backed-testing.md) — real storage targets, actual-app platform runners, and deterministic/opt-in OAuth modes
- [Code Signing](./signing.md) — macOS ad-hoc/release signing, iOS/Android prerequisites
- [Google Play](./google-play.md) — Play Console declarations for All files access and the `dataSync` foreground service, why there is no battery-optimisation exemption, notifications, and the demo video step by step
- [Platform E2E](./platform-e2e.md) — Android/iOS/macOS/web verification commands and FFI setup
- [Performance](./performance.md) — action map, engine and app-driven benchmarks against real remotes, optimisations and the remaining floor
- [Self-Hosted CI Runner](./self-hosted-runner.md) — Linux runner setup, labels, service, coverage, and APK artifacts
- [Testing strategy](./testing-strategy.md) — native `integration_test`, Appium comparison, unified automation suite
- [Cross-platform integration](./cross-platform-integration.md)
- [Sharing and background](./sharing-and-background.md)
- [UI/UX tooling](./ui-ux-tooling.md) — Dart MCP server, Widget Previews, goldens and agent-device
- [Passkeys](./passkeys/README.md) — WebAuthn/PRF vault unlock, platform association and testing
- [OAuth Credential Automation](./oauth-credential-automation.md) — repeatable browser-automation playbook for obtaining Google Drive / OneDrive / Dropbox OAuth credentials

## Archived material

Older generated delivery docs were moved to:

- [`archive/docs-legacy-2026-05-01/`](../archive/docs-legacy-2026-05-01)

Those files are preserved for reference, but they are not the source of truth for the current codebase.
