# Syncter self-host

Single-host deployment assets for Syncter: one `syncter` container and one
SQLite database (or PostgreSQL through `DATABASE_URL`). No Syncter Cloud
account, service, key, or telemetry endpoint is involved.

> **Status:** the server implements accounts, device sessions, key bundles,
> optional MFA, email verification/reset, social sign-in, workspaces and the
> embedded Flutter web placeholder. The remaining gaps are listed in
> [Current server gaps](#current-server-gaps).

## Files

| File | Purpose |
|---|---|
| `docker-compose.yml` | One `syncter` service, loopback port 8080, `/data` volume, healthcheck, read-only root |
| `Dockerfile` | Multi-stage Go build (`golang:1.26-alpine` → `alpine:3.22`), non-root uid 10001 |
| `Dockerfile.dockerignore` | Keeps `.env`, backups, and data out of the Docker build context |
| `.env.example` | All configuration, with secret warnings |
| `backup.sh` | Stop, copy SQLite, verify sizes/checksums, restart |
| `restore.sh` | Verify, stop, restore DB, fix ownership, start |
| `smoke.sh` | Health → signup → login |
| `helm/syncter/` | Minimal Deployment/Service/PVC/Secret/ConfigMap/probes chart |

Build with BuildKit (modern Docker Compose does this by default) so
`Dockerfile.dockerignore` is honored and `.env`, `backups/`, and `data/` are not
sent to the build daemon. The legacy builder ignores that file; with it, the
repository-root `.dockerignore` still keeps the final image free of those paths,
but the context still contains them. The image builds for the host CPU
architecture; use Buildx if you need a multi-architecture image.

Requirements: Docker Engine + Compose v2, `openssl` for secrets, `curl` and
`jq` for smoke, a domain + TLS reverse proxy for production, and SMTP for
email codes. The build uses the `restic-fork` submodule, so clone with
submodules or run `git submodule update --init --recursive` first.

## Quickstart (single host, evaluation)

```bash
cd deploy/selfhost
cp .env.example .env
chmod 600 .env

# Generate each secret separately and paste it into .env. Do not reuse them.
openssl rand -base64 32        # JWT_SECRET
openssl rand -base64 32        # DATA_ENCRYPTION_KEY

$EDITOR .env
```

Minimum values to change:

```dotenv
JWT_SECRET=<generated>
DATA_ENCRYPTION_KEY=<generated>
SYNC_SERVER_PUBLIC_URL=https://sync.example.com
INSTANCE_NAME="Example Syncter"
SMTP_HOST=smtp.example.com
SMTP_USER=...
SMTP_PASS=...
SMTP_FROM="Syncter <noreply@example.com>"
```

Then:

```bash
docker compose up -d --build
docker compose ps
curl -fsS http://127.0.0.1:8080/api/v1/health
./smoke.sh
```

`smoke.sh` creates no account. It checks health, key derivation, a refused
sign-in, and that removed routes answer 404.

The default bind is `127.0.0.1:8080`. Put a TLS reverse proxy on the same host,
or set `SYNCTER_HTTP_BIND=0.0.0.0` only behind a firewall.

`DB_PATH` is set to `/data/sync.db`, and the container's working directory is
`/data`. The current server opens `sync.db` relative to `/data`, so the same
file is used and survives restarts. Once the server reads `DB_PATH`, no data
migration is needed.

## Reverse proxy and TLS

Run Caddy, Nginx, or Traefik on the host and proxy to `127.0.0.1:8080`.

Caddy:

```caddyfile
sync.example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:8080
}
```

Nginx:

```nginx
server {
    listen 443 ssl http2;
    server_name sync.example.com;

    ssl_certificate     /etc/letsencrypt/live/sync.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/sync.example.com/privkey.pem;

    client_max_body_size 128m;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

Notes:

- `SYNC_SERVER_PUBLIC_URL` must be the exact external origin, e.g.
  `https://sync.example.com` with no trailing slash.
- Passkeys use the host of `SYNC_SERVER_PUBLIC_URL` as the RP ID. Set
  `WEBAUTHN_RP_ID` or `WEBAUTHN_ORIGINS` only when the apps use other origins.
- Register OAuth redirect URIs against that origin (web uses the deployed
  origin, usually with a trailing `/`; native apps keep their own schemes).
  Social sign-in callbacks are `<origin>/api/v1/accounts/social/{provider}/callback`
  for `google`, `apple`, `microsoft` and `github`. Only providers with
  `*_CLIENT_ID` and `*_CLIENT_SECRET` set are offered.
- Sign in with Apple keeps Apple's token encrypted only to revoke it when an account is
  deleted. Renew `APPLE_CLIENT_SECRET` before it expires (at most six months), or the
  revocation stays pending.
- Set `TRUST_PROXY=true` only when a trusted proxy overwrites the forwarded
  headers. Never trust client-supplied forwarding headers directly.
- Do not expose port 8080 directly to the internet without TLS and a firewall.
- The current server reserves `TRUST_PROXY`; forwarded-header handling lands
  with the proxy-aware server change. Configure the proxy correctly now.

## SMTP and email codes

Sign-up, password reset, start-over and device-approval mail carry one-time
codes. The codes are not key material.

| Variable | Meaning |
|---|---|
| `SMTP_HOST` / `SMTP_PORT` | Submission endpoint, usually `587` (STARTTLS) or `465` (implicit TLS) |
| `SMTP_USER` / `SMTP_PASS` | Dedicated SMTP credentials / app password |
| `SMTP_FROM` | Envelope/header sender |
| `SMTP_TLS` | `starttls`, `implicit`, or `none` (only on a trusted local relay) |

Operational checklist:

- Publish SPF, DKIM, and DMARC for the sending domain; verify delivery to major
  providers.
- Use a dedicated app password, not the operator's primary mailbox password.
- Rate-limit at the MTA as well as the application.
- Test a password reset on a test account. Confirm the alert reaches the
  other signed-in devices.
- Do not put codes, reset links or keys in logs or tickets.

The server sends OTP and verification email through these variables. In
`APP_ENV=dev/test` it logs codes instead of requiring SMTP; never use that mode
in production.

## Backup and restore

`backup.sh` stops the service for a consistent SQLite copy, copies the DB
(+ `-wal`/`-shm` if present), verifies the SQLite header and sizes, writes
`SHA256SUMS` + `manifest.txt`, restarts the service, and leaves old backups
alone.

```bash
./backup.sh
./backup.sh --keep-stopped     # leave it down for maintenance
```

Result:

```
backups/20261026T120000Z/
├── sync.db
├── SHA256SUMS
└── manifest.txt
```

Restore:

```bash
./restore.sh backups/20261026T120000Z
# interactive: type RESTORE
./restore.sh backups/20261026T120000Z --yes
./restore.sh backups/20261026T120000Z --yes --no-start
```

The restore script verifies checksums, stops the service, copies into the
`/data` volume, fixes ownership to `10001:10001`, and starts it again.

If `DB_PATH` is not the default, pass `DB_PATH_IN_CONTAINER` to `backup.sh`.
`restore.sh` writes the database to `/data/sync.db`.

Rules:

- Encrypt backups at rest and keep at least one copy off-host.
- Run a restore drill quarterly on a separate host.
- `docker compose down -v` deletes the `syncter-data` volume. Never use `-v`
  unless you intend to destroy the database.
- `restore.sh` does not delete backups and does not remove the volume.

## Health, logs, and operations

```bash
docker compose ps
curl -fsS http://127.0.0.1:8080/api/v1/health
docker compose logs -f --tail=200 syncter
docker inspect --format '{{.State.Health.Status}}' \
  "$(docker compose ps -q syncter)"
```

- Health endpoint: `GET /api/v1/health` → `{"status":"ok",...}`.
- SQLite is single-writer. Run exactly **one** replica;
  never scale horizontally behind a load balancer.
- Read-only root filesystem; the only writable paths are `/data` and the `/tmp`
  tmpfs. If a future feature needs another scratch path, add a tmpfs explicitly.
- Graceful shutdown is 30s. `backup.sh` stops the service rather than copying a
  live SQLite file.
- Logs are plain text today; do not log secrets/OTPs. Ship logs off-host if you
  need retention beyond the container's `json-file` rotation.
- No metrics endpoint is included yet. Use host/container metrics and the health
  check until a metrics change lands.
- Startup fails fast if `JWT_SECRET` or `DATA_ENCRYPTION_KEY` is missing from
  `.env` because Compose requires them.

## Upgrade and rollback

```bash
./backup.sh
docker compose build --pull
docker compose up -d
docker compose ps
./smoke.sh
```

- Pin image tags (`SYNCTER_IMAGE_TAG=2026-10-26`) and keep the previous image
  locally for rollback.
- SQLite migrations run on startup and are forward-only. A backup is mandatory
  before every upgrade.
- Rollback: set `SYNCTER_IMAGE_TAG` to the previous tag and `docker compose up -d`.
  If a schema migration is incompatible with the old binary, restore the backup
  instead of downgrading in place.
- `docker compose down` preserves the named volume; only `-v` removes it.

## Helm

The chart is a minimal single-replica Deployment + Service + PVC + Secret +
ConfigMap with health probes and a read-only root filesystem.

```bash
kubectl create namespace syncter

kubectl -n syncter create secret generic syncter-secrets \
  --from-literal=JWT_SECRET="$(openssl rand -base64 32)" \
  --from-literal=DATA_ENCRYPTION_KEY="$(openssl rand -base64 32)" \
  --from-literal=SMTP_PASS='...'

helm upgrade --install syncter ./helm/syncter \
  --namespace syncter \
  --set secrets.existingSecret=syncter-secrets \
  --set config.SYNC_SERVER_PUBLIC_URL=https://sync.example.com \
  --set config.INSTANCE_NAME='Example Syncter' \
  --set persistence.storageClassName=standard
```

- Use a Secret manager / sealed secret in production; shell history is not a
  secret store.
- The PVC is annotated `helm.sh/resource-policy: keep`, so `helm uninstall`
  leaves the data volume. Delete it explicitly only after a verified backup.
- Ingress/TLS and HSM device plugins are not included; use your cluster's
  ingress/cert-manager and the HSM vendor's device setup.
- The chart refuses `replicaCount != 1` and refuses to render without either an
  existing Secret or `secrets.create=true`.

## Operator responsibilities and support boundary

When you run this instance:

- You are the operator of the instance. You must publish your own retention
  and transparency policies.
- Syncter upstream does **not** have your admin credentials, database or
  secrets. It cannot reset a user's password or recover this instance's data.
  Do not promise otherwise.
- Backups are end-to-end encrypted with keys the server cannot open. The
  operator cannot decrypt users' backups.
- Support is community/best-effort unless you have a separate paid agreement.
  No remote administration without explicit, documented consent.
- You are responsible for SMTP, TLS, backups, restore drills, key rotation,
  audit review and incident response.
- No Syncter Cloud calls are made for core functionality. The only expected
  outbound connections are your SMTP relay, any OAuth providers you
  configure, and the SSO issuers you configure. `TELEMETRY` is forced `off` in
  Compose and Helm.

## Current server gaps

- `TRUST_PROXY`, `TELEMETRY`, and `INSTANCE_NAME` are reserved
  instance-policy variables; the server does not emit telemetry.
- The embedded web UI is `placeholder.html` unless you separately build the
  Flutter `web_embedded` assets into `go/cmd/server/embedded_web`. The Dockerfile
  does not build Flutter and makes no CDN assumptions.
- Rate limits are per-process. Multi-replica deployments need edge limits and
  trusted proxy configuration (not yet implemented).
