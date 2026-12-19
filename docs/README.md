# Syncter Docs

These docs describe the implementation that is currently in this repository.

## Start here

- [Architecture](./architecture.md): runtime variants, capability policy, repository session facade, and transport split
- [Build And Run](./build-and-run.md)
- [Sync Server](./sync-server.md)
- [Accounts architecture](./accounts-architecture.md) — agreed design (not built yet): keys held locked on the server, recovery, devices, workspaces, SSO, key hardening, funding
- [File browser plan](./file-browser-plan.md) — agreed plan (not built yet): Files as one browser for this device, connections, backup versions and sync pairs; transfers queue; pins; search; desktop WebDAV drive
- [Working-Folder Sync Report](./folder-sync-feature-report.md) — S3Drive feature benchmark, rclone-based SyncPair architecture, restic user-facing gaps, phased plan, and open decisions
- [Local/Backend Sync Analysis](./local-backend-sync-analysis.md) — why restic has no sync, cloud-independence map, and the corrected local-sync plan
- [Web Feature Report](./web-feature-report.md)
- [Integration Test Plan](./integration-test-plan.md) — Docker-based backend integration tests (Phases 1–5 implemented, 6–7 planned)
- [Target-backed Testing](./target-backed-testing.md) — real storage targets, actual-app platform runners, and deterministic/opt-in OAuth modes
- [Notesnook Security Review](./notesnook-security-review.md) — how Notesnook handles recovery keys, email reset, 2FA, and what Syncter should copy or avoid
- [Code Signing](./signing.md) — macOS ad-hoc/release signing, iOS/Android prerequisites
- [Google Play](./google-play.md) — Play Console declarations for All files access and the `dataSync` foreground service, why there is no battery-optimisation exemption, notifications, and the demo video step by step
- [Platform E2E](./platform-e2e.md) — Android/iOS/macOS/web verification commands and FFI setup
- [Performance](./performance.md) — action map, engine and app-driven benchmarks against real remotes, optimisations and the remaining floor
- [Self-Hosted CI Runner](./self-hosted-runner.md) — Linux runner setup, labels, service, coverage, and APK artifacts
- [Testing strategy](./testing-strategy.md) — native `integration_test`, Appium comparison, unified automation suite
- [Cross-platform integration](./cross-platform-integration.md)
- [Sharing and background](./sharing-and-background.md)
- [Event sync analysis](./event-sync-analysis.md)
- [Folder sync decisions](./folder-sync-decisions.md)
- [Background sync final plan](./research/background-sync-final-plan.md)
- [Background sync strategies](./research/background-sync-strategies.md)
- [Design deliverable (FigCraft)](./design-figcraft.md) — Screen tone design system, flows, prototype, wireframes, every phone/desktop screen and state, landing page and handoff
- [Three-tab implementation map](./three-tab-implementation.md) — Files / Backup / Settings shell, action map and known limits
- [Screen tone coverage audit](./audits/screen-tone-coverage.md) — current screen, state, dialog, job and message inventory with code references
- [App UI audit](./audits/app-ui-inventory.md) — historical screen/action/dialog/state sweep and missing-state plan
- [Design coverage audit](./audits/design-coverage.md) — historical frame inventory, missing screens, cover-to-landing watermark anatomy
- [UX options](./audits/ux-options.md) — three information-architecture options, landing hero and trust checklist
- [UI/UX modernisation](./ui-ux-modernisation.md) — historical tooling research and audit
- [UI/UX tooling](./ui-ux-tooling.md) — Dart MCP server, Widget Previews, goldens and agent-device
- [UI/UX review (November 2026)](./audits/ui-ux-review-2026-11.md)
- [Device UX review (29 November 2026)](./audits/ux-device-review-2026-11-29.md)
- [Passkeys](./passkeys/README.md) — WebAuthn/PRF vault unlock, platform association and testing
- [Implementation Status](./implementation-status.md) — what is functional, verification evidence, and remaining gaps (passkeys, HSM/TPM, notifications)
- [Option B Full Implementation Plan](./option-b-full-implementation-plan.md) — end-to-end delivery plan for E2E defaults, opt-in Cloud Recovery, 2FA/social, and full self-host
- [Cloud Recovery by Syncter](./cloud-recovery-escrow-spec.md) — opt-in HSM/KMS escrow, email-OTP recovery with delay/cancel, and honest provider-assisted claims
- [Option B v2: Password or Passkey](./option-b-v2-password-or-passkey-plan.md) — final credential model, optional recovery/2FA, social login, and delivery plan
- [Option B: E2E Recovery & Value Key (v1 reference)](./option-b-e2e-recovery-integrity-spec.md) — detailed key hierarchy/integrity reference, social sign-in, optional 2FA/email, recovery/reset paths, integrity design, and the technical→user value dictionary
- [One Account Password & Naming](./account-password-and-naming-analysis.md) — single-password key hierarchy, recovery/reset options, and user-facing backup terminology
- [OAuth Credential Automation](./oauth-credential-automation.md) — repeatable browser-automation playbook for obtaining Google Drive / OneDrive / Dropbox OAuth credentials
- [Dropbox OAuth Investigation](./dropbox-oauth-investigation.md) — root causes of the Dropbox/Google SSO stall, provider redirect rules, and live verification evidence

## Archived material

Older generated delivery docs were moved to:

- [`archive/docs-legacy-2026-05-01/`](../archive/docs-legacy-2026-05-01)

Those files are preserved for reference, but they are not the source of truth for the current codebase.
