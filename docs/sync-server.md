# Sync Server

The sync server lives in [`go/cmd/server/`](/go/cmd/server).

It uses:

- SQLite via Gorm
- JWT-based auth
- encrypted storage for mirrored OAuth and repository payloads

## What the server owns

- account signup, login, and token refresh
- one-click OAuth brokering
- storage for optional custom OAuth app credentials
- mirrored repository credentials for cross-device onboarding
- synchronized settings documents
- embedded web asset serving

## What the server does not own

- running backups
- running restores
- direct repository access for the native app

Those operations stay in the FFI and Wasm adapter layer.

## Main route groups

From [`main.go`](/go/cmd/server/main.go):

- `/api/v1/auth/*`
- `/api/v1/oauth/*`
- `/api/v1/sync`
- `/api/v1/sync/documents/{kind}`
- `/api/v1/repositories`
- `/api/v1/repositories/credentials`
- `/api/v1/settings`
- `/api/v1/health`

Additional handlers are registered for:

- embedded local repository access
- embedded web asset hosting

## Synchronized settings

The current synchronized document kinds are:

- `sync_preferences`
- `appearance_settings`
- `global_backup_defaults`

Conflict state is tracked locally by the Flutter app and can require explicit review before applying server changes.

## Mirrored repositories

The Flutter client can pull mirrored repository credentials from the server and reconstruct local repository definitions for a new device.

That flow is implemented in:

- [`mirrored_repository_sync_service.dart`](/frontend/lib/src/features/sync/data/mirrored_repository_sync_service.dart)
- [`sync_client_service.dart`](/frontend/lib/src/features/auth/data/sync_client_service.dart)

## Embedded web serving

When the embedded web build is bundled into the server, the app is served from:

- [`go/cmd/server/embedded_web/`](/go/cmd/server/embedded_web)

This allows the browser client to operate against machine-local repositories on the server host where that mode is supported.
