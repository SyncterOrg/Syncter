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
  the job queue, backup schedules and policies, the settings that signed-in devices share, and the conflicts screen
- `features/account`:
  sign-up, sign-in, passkeys, devices, and workspaces
- `core/database`:
  Drift-backed local state
- `core/ffi`:
  typed bridge to native Go and Go/Wasm entrypoints

## Flutter runtime coordination

The Flutter client keeps most cross-platform branching behind a small set of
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
  internal transport to the bridge, plus bridge-side remote config refresh and restore

This keeps screens such as backup, restore, dashboard, settings, snapshot
browser, setup, and background backup queue flows on the same repository
connection contract.

## 2. Go adapter

The Go code under [`go/`](../go) is the operational core.

It provides:

- native FFI exports from [`go/cmd/ffi/`](../go/cmd/ffi)
- browser-safe Wasm entrypoints from [`go/cmd/wasm/`](../go/cmd/wasm)
- repository and backend abstractions in `go/internal/backend` and `go/internal/adapter`

The adapter exposes operations for:

- connect / initialize repository
- list snapshots and directories
- backup and restore
- prepare repository / stats
- prune and check
- diff, forget, rewrite, and extract
- remote registration from a login in the key store

Repository operations (open, prune, forget, check, rewrite, stats, backup
filters, the snapshot tree walk, error codes) live once in
[`go/internal/resticops`](../go/internal/resticops). The FFI library and the
Wasm module only decode requests and encode responses around it. Each operation takes the same repository lock
the restic CLI takes (exclusive for prune, forget and check; non-exclusive for
backup, rewrite and copy).

### Repository format

Repositories use restic's standard layout (`config`, `keys/`, `locks/`,
`snapshots/`, `index/`, `data/<2 hex>/<id>`), so the restic CLI can open them
with a password key added in the backup's settings.
[`go/internal/backend`](../go/internal/backend) reads and writes it.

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
the file `device-name` beside the vault and never changes. The web app uses the
name this browser has in the account's device list and four characters made from
the time of its first sign-in, which the server keeps when the browser signs in
again with a new device id. Without an account it says `browser-upload`.

## 3. Sync server

The server entrypoint is [`go/cmd/server/main.go`](../go/cmd/server/main.go).

It is responsible for:

- account sign-up, sign-in, sessions, and devices
- two-step sign-in, passkeys and security keys, and social and company sign-in
- encrypted key copies and the account key bundle, which the devices read and write
- workspaces, invites, roles, policies, restore requests, and the audit log
- encrypted file shares, and the public keys they are locked to
- storage OAuth brokering with the server's own apps
- serving the embedded web build

Backup access keys, storage logins, backup settings and app settings travel in
the account key bundle. It is encrypted on the devices, and the server cannot
open it. Google Drive, OneDrive and Dropbox sign-ins pass through the server
when they are made and renewed; it does not store them. With a person's own OAuth
app, the device signs in and renews at the provider itself, and the app's client ID
and secret are in the same encrypted bundle.

The server is not the execution engine for backups. Repository access still happens through the adapter layer.

## Runtime model

Syncter supports three runtime modes:

- native:
  full filesystem access and full backup/restore workflow
- `web_standalone`:
  browser build for remote repository browsing and maintenance
- `web_embedded`:
  the same browser build, delivered by the Go server; it opens no files or backups on the server's own disk

The variant is selected with `APP_VARIANT`.

In practice, the runtime decides the UI capability policy: whether a repository can be used in the current build, and whether backup or restore uses browser-specific UI affordances. A web build offers no backup in a local folder.

## Local data

Native builds keep the Drift database in the file `syncter.sqlite`; web builds keep it in the browser. The `syncter` CLI and the scheduler open the same file through [`go/internal/store`](../go/internal/store). Its schema is generated from the app's (`UPDATE_GO_SCHEMA=1 flutter test test/core/database/schema_golden_test.dart`). A database of another schema version is refused and stays as it is.

Backup locations, connections, schedules, folder sync pairs and jobs are rows. The row of a connection or a backup holds the token of its storage login and the fields that are shown; the login itself, the backup keys and the folder sync keys are in the engine's key store.

### The phone's own backup

iCloud and Android back up one folder of the app, `phone_copy`. The rest of the data folder is left out: `AppDelegate.swift` excludes it on iOS, and `res/xml/data_extraction_rules.xml` and `backup_rules.xml` include only `phone_copy` on Android. The app asks the engine for a new copy (`PhoneCopyWrite`) each time it goes to the background.

The copy is a database with the rows another phone can use: settings, backups, connections and folder sync pairs. The pairs are switched off and have no last run. Lists of file names, history, transfers and pins are not in it. Without an account it also has the vault file, once the recovery key was saved. `SyncterConfigure` puts the copy in place when the app starts without a database.

## Restic fork workspace

[`restic-fork/`](../restic-fork) is a separate git repository checked out on `expose-internals`.

Use it when Syncter needs changes that must live in the restic fork itself. The intended remote target for that fork is `github.com/SyncterOrg/restic`.
