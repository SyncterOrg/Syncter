# Syncter Docs

These docs describe the implementation that is currently in this repository.

## Start here

- [Architecture](./architecture.md): runtime variants, capability policy, repository session facade, and transport split
- [Build And Run](./build-and-run.md)
- [Sync Server](./sync-server.md)
- [Working-Folder Sync Report](./folder-sync-feature-report.md) — S3Drive feature benchmark, rclone-based SyncPair architecture, restic user-facing gaps, phased plan, and open decisions
- [Local/Backend Sync Analysis](./local-backend-sync-analysis.md) — why restic has no sync, cloud-independence map, and the corrected local-sync plan
- [Web Feature Report](./web-feature-report.md)
- [Integration Test Plan](./integration-test-plan.md) — Docker-based backend integration tests (Phases 1–5 implemented, 6–7 planned)
- [Target-backed Testing](./target-backed-testing.md) — real storage targets, actual-app platform runners, and deterministic/opt-in OAuth modes
- [Notesnook Security Review](./notesnook-security-review.md) — how Notesnook handles recovery keys, email reset, 2FA, and what Syncter should copy or avoid
- [Code Signing](./signing.md) — macOS ad-hoc/release signing, iOS/Android prerequisites
- [Platform E2E](./platform-e2e.md) — Android/iOS/macOS/web verification commands and FFI setup
- [Performance](./performance.md) — action map, engine and app-driven benchmarks against real remotes, optimisations and the remaining floor
- [Self-Hosted CI Runner](./self-hosted-runner.md) — Linux runner on `user@192.0.2.17`, labels, service, coverage, and APK artifacts
- [Design deliverable (FigCraft)](./design-figcraft.md) — Screen tone design system, flows, prototype, wireframes, every phone/desktop screen and state, landing page and handoff
- [Three-tab implementation map](./three-tab-implementation.md) — Files / Backup / Settings shell, action map and known limits
- [App UI audit](./audits/app-ui-inventory.md) — complete screen/action/dialog/state sweep and missing-state plan
- [Design coverage audit](./audits/design-coverage.md) — frame inventory, missing screens, cover-to-landing watermark anatomy
- [UX options](./audits/ux-options.md) — three information-architecture options, landing hero and trust checklist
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
