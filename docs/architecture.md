# Architecture

Syncter has three main execution layers.

## 1. Flutter client

The Flutter app lives under [`frontend/lib/src/`](/frontend/lib/src).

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

## 2. Go adapter

The Go code under [`go/`](/go) is the operational core.

It provides:

- native FFI exports from [`go/cmd/ffi/`](/go/cmd/ffi)
- browser-safe Wasm entrypoints from [`go/cmd/wasm/`](/go/cmd/wasm)
- repository and backend abstractions in `go/internal/backend` and `go/internal/adapter`

The adapter currently exposes operations for:

- connect / initialize repository
- list snapshots and directories
- backup and restore
- prepare repository / stats
- prune and check
- diff, forget, rewrite, and extract
- remote registration for OAuth-backed backends

## 3. Sync server

The server entrypoint is [`go/cmd/server/main.go`](/go/cmd/server/main.go).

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

## Local data

Native builds store Drift data in `syncter.sqlite`. Existing installs are migrated forward from the legacy `restic_client.sqlite` filename on first launch.

Repository metadata is normalized into Drift tables, with legacy secure-storage migration still present in [`repository_config_service.dart`](/frontend/lib/src/features/dashboard/data/repository_config_service.dart).

## Restic fork workspace

[`restic-fork/`](/restic-fork) is a separate git repository checked out on `expose-internals`.

Use it when Syncter needs changes that must live in the restic fork itself. The intended remote target for that fork is `github.com/SyncterOrg/restic`.
