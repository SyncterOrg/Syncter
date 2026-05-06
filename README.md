# Syncter

Syncter is a Flutter + Go backup client built around `restic` and `rclone`.

It ships as:

- a native Flutter app for desktop and mobile
- a standalone web build backed by Go/Wasm for remote repository access
- an embedded web build served from the Go sync server

The project is local-first. Backup data access happens through the Go adapter, while the sync server is used for account auth, OAuth brokering, and device-to-device mirroring of settings and repository metadata.

## What Syncter currently does

- Connect or create repositories for local storage and remote backends
- Run backups and restores in native builds
- Run browser-upload backups plus browser-safe restore and maintenance flows in standalone web for remote repositories
- Browse snapshots, inspect file trees, diff snapshots, forget snapshots, prune repositories, and extract files
- Support OAuth-assisted setup for Google Drive, OneDrive, Dropbox, and Cloudflare R2
- Mirror repository definitions and selected settings across signed-in devices

## Runtime differences

- Native app:
  full backup, restore, local repositories, notifications, filesystem access
- Standalone web:
  remote repository browsing, browser-upload backup, browser restore downloads, and browser-safe maintenance for remote repositories, but no machine-local repository access
- Embedded web:
  same browser workflow plus access to machine-local repositories through the server host

## Runtime coordination

- `AppRuntime` classifies the active variant.
- `RepositoryCapabilities` centralizes repository availability and backup/restore UI policy.
- `SelectedRepositorySessionFacade` centralizes selected or explicit repository resolution plus connect behavior.
- `FFIRepository` delegates runtime-specific execution to bridge and embedded-local transports.

## Repository layout

- [`frontend/`](/frontend) Flutter application
- [`go/`](/go) Go FFI layer, Wasm entrypoint, and sync server
- [`restic-fork/`](/restic-fork) local restic fork workspace
- [`docs/`](/docs) current implementation docs
- [`archive/docs-legacy-2026-05-01/`](/archive/docs-legacy-2026-05-01) archived pre-rename documentation set

## Build entrypoints

```bash
./build_variants.sh help
./build_variants.sh web-standalone
./build_variants.sh web-embedded-server
./build_variants.sh linux
./build_variants.sh android-apk
```

`./build_ffi.sh` builds the Go shared library and the web Wasm artifact.

## Canonical paths

- App repo path: `github.com/SyncterOrg/Syncter`
- Go module path: `github.com/SyncterOrg/Syncter/go`
- Restic fork target: `github.com/SyncterOrg/restic`

## Docs

- [Docs Index](/docs/README.md)
- [Architecture](/docs/architecture.md)
- [Build And Run](/docs/build-and-run.md)
- [Sync Server](/docs/sync-server.md)
