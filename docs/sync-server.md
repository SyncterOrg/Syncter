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

## Production deployment (api.syncter.com)

The current production deploy runs behind the Pangolin/Traefik reverse proxy on
`192.0.2.1`:

- **Host port:** `1916` (systemd unit `syncter-server`, user `syncter`)
- **Binary:** `/usr/local/bin/syncter-server` (glibc-linked; built from
  `go/cmd/server/Dockerfile.e2e` with a Debian-based `golang:1.25` build image —
  the Alpine base produces a musl binary that fails with `status=203/EXEC` on the
  Ubuntu host)
- **Env file:** `/etc/syncter/env` (root-only, `0600`); keys: `PORT`, `JWT_SECRET`,
  `DATA_ENCRYPTION_KEY`, plus the `GOOGLE_*` / `ONEDRIVE_*` / `DROPBOX_*` managed
  OAuth credentials
- **Working dir:** `/var/lib/syncter` (holds `sync.db`)
- **Reverse proxy:** router blocks `syncter-redirect` (port 80 → 443) and
  `syncter-router` (port 443, letsencrypt) added to
  `~/pangolin/config/traefik/dynamic_config.yml`, with service
  `syncter-service → http://172.25.0.1:1916`

### Production OAuth callback URLs

The web build uses `Uri.base` as its OAuth redirect URI. The provider consoles
must therefore register the deployed origin (trailing slash included):

```
https://api.syncter.com/
```

- **Google:** add to the OAuth client's *Authorized redirect URIs*
- **OneDrive:** add under *Authentication → Redirect URIs* (web platform)
- **Dropbox:** add to *Redirect URIs*

The native app continues to use `syncter://oauth/callback` (OneDrive) and
`http://localhost:<port>/oauth/callback` (Google/Dropbox loopback).
