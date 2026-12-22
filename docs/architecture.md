# Architecture

Syncter has three main execution layers.

## 1. Flutter client

The Flutter app lives under [`frontend/lib/src/`](../frontend/lib/src).

Key areas:

- `features/setup`:
  repository creation, repository connection, and OAuth-assisted setup
- `features/dashboard`:
  repository selection, snapshot detail, and repository operations
- `features/backup` and `features/restore`:
  native backup and restore flows
- `features/sync`:
  mirrored repository sync and synchronized settings conflict handling
- `core/database`:
  Drift-backed local state
- `core/ffi`:
  typed bridge to native Go and Go/Wasm entrypoints

## Flutter runtime coordination

The Flutter client now keeps most cross-platform branching behind a small set of
shared coordination layers instead of repeating runtime checks inside each
screen or controller.

- [`frontend/lib/src/core/platform/app_runtime.dart`](../frontend/lib/src/core/platform/app_runtime.dart):
  canonical runtime classification for native, standalone web, and embedded web
- [`frontend/lib/src/core/platform/repository_capabilities.dart`](../frontend/lib/src/core/platform/repository_capabilities.dart):
  typed capability policy for repository availability, backup UI mode, restore UI mode, and mutation support
- [`frontend/lib/src/core/ffi/selected_repository_session.dart`](../frontend/lib/src/core/ffi/selected_repository_session.dart):
  small application facade for loading the selected or explicit repository, deriving the effective remote, and connecting consistently across UI and background flows
- [`frontend/lib/src/core/ffi/repository.dart`](../frontend/lib/src/core/ffi/repository.dart):
  public repository API that stays stable for callers while delegating runtime-specific behavior to transport strategies
- [`frontend/lib/src/core/ffi/repository_transport.dart`](../frontend/lib/src/core/ffi/repository_transport.dart):
  internal transport implementations for bridge-backed repositories and embedded-web machine-local repositories, plus bridge-side remote config refresh and restore

This keeps screens such as backup, restore, dashboard, settings, snapshot
browser, setup, and background backup queue flows on the same repository
connection contract.

## 2. Go adapter

The Go code under [`go/`](../go) is the operational core.

It provides:

- native FFI exports from [`go/cmd/ffi/`](../go/cmd/ffi)
- browser-safe Wasm entrypoints from [`go/cmd/wasm/`](../go/cmd/wasm)
- repository and backend abstractions in `go/internal/backend` and `go/internal/adapter`

The adapter currently exposes operations for:

- connect / initialize repository
- list snapshots and directories
- backup and restore
- prepare repository / stats
- prune and check
- diff, forget, rewrite, and extract
- remote registration for OAuth-backed backends
- repository layout status and upgrade

Repository operations (open, prune, forget, check, rewrite, stats, backup
filters, the snapshot tree walk, error codes) live once in
[`go/internal/resticops`](../go/internal/resticops). The FFI library, the Wasm
module and the sync server's embedded local repositories only decode requests
and encode responses around it. Each operation takes the same repository lock
the restic CLI takes (exclusive for prune, forget and check; non-exclusive for
backup, rewrite and copy).

### Repository format

New repositories use restic's standard layout (`config`, `keys/`, `locks/`,
`snapshots/`, `index/`, `data/<2 hex>/<id>`), so the restic CLI can open them
with an exported key. Repositories created by earlier Syncter versions use a
legacy layout (`key/`, `lock/`, `snapshot/`, flat `data/<id>`).
[`go/internal/backend`](../go/internal/backend) detects the layout from one
root listing, keeps writing the legacy layout for legacy repositories so older
app versions on other devices keep working, and reads both layouts whenever
both may hold files. **Settings → Upgrade backup format** moves a legacy
repository to the standard layout under an exclusive lock (server-side moves
where the provider supports them; safe to re-run after an interruption).
Older Syncter versions cannot open a repository after the upgrade.

Backend access is wrapped like the restic CLI does: connection limiting plus
bounded retries (2 minutes) for transient errors. Native builds enable restic's
local cache in the app cache directory, so index, snapshot and tree data are
not downloaded on every open. Diagnostic logging is off unless
`SyncterConfigure` enables it (debug builds) or `SYNCTER_DEBUG=1` is set.

Every reader and writer of a repository holds restic's lock, also a restore, a
ZIP export and a download, so a clean-up on any device waits for them. On
storage that cannot be written, reading goes on without a lock. After taking a
lock the engine checks that the repository's `config` file is still there (an
unplugged drive can leave an empty mount folder) and loads the index again.
Index, version, key and lock files are written under a temporary name and
renamed on storage without atomic uploads (local folders, SFTP, FTP, SMB).

Files that leave a backup in plain form for opening, previewing or sharing go
to `<cache>/decrypted/`, one folder each. The next start removes those older
than 24 hours.

Versions carry the device's host name, and the keep rules group by it. Phones
have none of their own (they say `localhost`), so the engine makes one from the
`device_name` in `SyncterConfigure` and four random characters. It is kept in
the file `device-name` beside the vault and never changes.

## 3. Sync server

The server entrypoint is [`go/cmd/server/main.go`](../go/cmd/server/main.go).

It is responsible for:

- user signup, login, and refresh
- server-managed OAuth brokering and custom OAuth app storage
- mirrored repository credential storage for new-device onboarding
- synchronized document storage for settings
- serving the embedded web build

The server is not the execution engine for backups. Repository access still happens through the adapter layer.

## Runtime model

Syncter supports three runtime modes:

- native:
  full filesystem access and full backup/restore workflow
- `web_standalone`:
  browser build for remote repository browsing and maintenance
- `web_embedded`:
  browser build hosted by the Go server, with server-host filesystem access for machine-local repositories

The variant is selected with `APP_VARIANT`.

In practice, the runtime affects two separate decisions:

- UI capability policy:
  whether a repository is visible or mutable in the current build, and whether backup or restore uses browser-specific UI affordances
- transport selection:
  whether repository operations go through the standard FFI bridge or through the embedded-web local transport that proxies to the Go sync server for server-host local paths

## Local data

Native builds store Drift data in `syncter.sqlite`. Existing installs are migrated forward from the legacy `restic_client.sqlite` filename on first launch.

Repository metadata is normalized into Drift tables, with legacy secure-storage migration still present in [`repository_config_service.dart`](../frontend/lib/src/features/dashboard/data/repository_config_service.dart).

## Restic fork workspace

[`restic-fork/`](../restic-fork) is a separate git repository checked out on `expose-internals`.

Use it when Syncter needs changes that must live in the restic fork itself. The intended remote target for that fork is `github.com/SyncterOrg/restic`.
