# Syncter Docs

These docs describe the implementation in this repository.

## Start here

- [Architecture](./architecture.md): runtime variants, capability policy, repository session facade, and transport split
- [Build And Run](./build-and-run.md)
- [Sync Server](./sync-server.md)
- [Integration Test Plan](./integration-test-plan.md) — Docker-based backend integration tests (Phases 1–5 implemented, 6–7 planned)
- [Target-backed Testing](./target-backed-testing.md) — real storage targets, actual-app platform runners, and deterministic/opt-in OAuth modes
- [Code Signing](./signing.md) — macOS ad-hoc/release signing, iOS/Android prerequisites
- [Platform E2E](./platform-e2e.md) — Android/iOS/macOS/web verification commands and FFI setup
- [Performance](./performance.md) — action map, engine and app-driven benchmarks against real remotes, what keeps it fast and the remaining floor
- [Testing strategy](./testing-strategy.md) — native `integration_test`, Appium comparison, unified automation suite
- [Cross-platform integration](./cross-platform-integration.md)
- [Sharing and background](./sharing-and-background.md)
- [Passkeys](./passkeys/README.md) — WebAuthn sign-in step, platform association and testing
