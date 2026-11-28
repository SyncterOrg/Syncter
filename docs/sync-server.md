# Sync Server

The sync server lives in [`go/cmd/server/`](../go/cmd/server).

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

From [`main.go`](../go/cmd/server/main.go):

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

- [`mirrored_repository_sync_service.dart`](../frontend/lib/src/features/sync/data/mirrored_repository_sync_service.dart)
- [`sync_client_service.dart`](../frontend/lib/src/features/auth/data/sync_client_service.dart)

## Embedded web serving

When the embedded web build is bundled into the server, the app is served from:

- [`go/cmd/server/embedded_web/`](../go/cmd/server/embedded_web)

This allows the browser client to operate against machine-local repositories on the server host where that mode is supported.

## Production deployment (api.syncter.com)

The API runs as a Docker Compose service on the Pangolin/Traefik host
`ubuntu@192.0.2.12` (public `192.0.2.1`, arm64):

- **Image:** `deploy/api/Dockerfile`, multi-stage. The build stage cross-compiles
  the CGO binary for arm64 on the amd64 CI runner (no QEMU); the runtime stage is
  `gcr.io/distroless/base-debian12` with only `/usr/local/bin/syncter-server`.
  The embedded Flutter web client is built into `go/cmd/server/embedded_web`
  before the image build.
- **Compose:** `deploy/api/docker-compose.yml`, copied to `/opt/syncter-api` on
  the host. Container `syncter-api` joins the external `pangolin` network; no
  host port is published.
- **Secrets:** `/opt/syncter-api/.env` (owner `ubuntu`, `0600`, never in git);
  keys: `JWT_SECRET`, `DATA_ENCRYPTION_KEY`, plus the `GOOGLE_*` / `ONEDRIVE_*` /
  `DROPBOX_*` managed OAuth credentials. The server refuses to start without
  `JWT_SECRET`; for local development only, `SYNCTER_INSECURE_DEV_DEFAULTS=1`
  enables a built-in default.
- **Data:** `/var/lib/syncter` (holds `sync.db`) is bind-mounted at `/data`; the
  container runs as the host's `syncter` user (`999:987`).
- **Health:** `syncter-server healthcheck` probes `/api/v1/health` (distroless
  has no wget/curl). `docker compose up --wait` fails the deploy if it never
  turns healthy.
- **Reverse proxy:** `~/pangolin/config/traefik/dynamic_config.yml` routers
  `syncter-redirect` (80 → 443) and `syncter-router` (443, Let's Encrypt
  HTTP-01), service `syncter-service → http://syncter-api:8080`.
- **DNS:** `deploy/api/dns.sh` upserts the `api.syncter.com` A record with the
  Cloudflare `cf` CLI. It stays DNS-only so the HTTP-01 challenge reaches
  Traefik.

### Auto-deploy

Every green push to `main` runs the last steps of `.github/workflows/self-hosted.yml`
on the self-hosted runner: build the embedded web client, `docker buildx build
--platform linux/arm64`, then `deploy/api/deploy.sh <sha>`, which streams the
image over SSH (`docker save | docker load`), copies the compose file, and runs
`docker compose up -d --wait`. The host keeps the running image and one previous
tag.

Roll back by hand on the host:

```bash
cd /opt/syncter-api
docker images syncter-api            # pick the previous tag
SYNCTER_API_TAG=<tag> docker compose up -d --wait
```

The former systemd unit `syncter-server` (port 1916) is disabled but left
installed; `sync.db.pre-docker-*` in `/var/lib/syncter` is the database copy
taken at the cut-over.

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

### Embedded web build requirements (web UI)

The web UI served at `https://api.syncter.com/` is the Flutter `web_embedded`
build compiled into the Go binary. Three things are required for it to render
in production:

1. **Same-origin server URL** — the embedded build defaults to the same origin
   at runtime (`sync_client_service.dart` resolves `Uri.base.origin` for the
   embedded variant), so no `SYNC_SERVER_URL` dart-define is needed. Passing
   `--dart-define=SYNC_SERVER_URL=https://api.syncter.com` is also fine.
2. **Local CanvasKit** — Flutter's default CDN canvaskit (`gstatic.com`) is
   blocked/slow in some environments and the app hangs on a spinner. The
   committed template `frontend/web/flutter_bootstrap.js` passes
   `canvasKitBaseUrl: "canvaskit/"` to the loader, so every web build loads
   CanvasKit from its own origin; no manual patch is needed.
3. **Official drift worker** — `frontend/web/drift_worker.dart.js` must be the
   prebuilt `drift_worker.js` from the matching drift release
   (`github.com/simolus3/drift/releases/download/drift-2.31.0/drift_worker.js`).
   A stale worker (built against an older drift) crashes on startup, leaving the
   app stuck on the DB-open spinner. Do **not** regenerate it with
   `dart compile js` — the hand-compiled output is incompatible.

Also set `Cache-Control: no-cache` on embedded web responses (done in
`web_embedded.go`) so browsers revalidate and pick up new deploys instead of
heuristic-caching Flutter's unhashed entrypoint names.
