# Syncter self-host

Single-host deployment assets for Syncter: one `syncter` container, one SQLite
database, and a recovery KMS that runs **inside the same server process**. No
Syncter Cloud account, service, key, or telemetry endpoint is involved.

> **Status:** the server now implements the vault, optional MFA, email
> verification/reset, social sign-in, and Cloud Recovery/KMS routes. The
> remaining gaps are HSM/TPM key custody, some reserved instance-policy
> variables, and the embedded Flutter web bundle. See
> [Current server gaps](#current-server-gaps).

## Design: one process, no `recovery-kms` service

```
┌──────────────────────────────── syncter container ───────────────────────────────┐
│  Go HTTP server :8080                                                            │
│    ├─ auth / sync / settings / embedded web placeholder                          │
│    ├─ SQLite  /data/sync.db                                                      │
│    └─ recovery KMS (in-process)                                                   │
│         ├─ root key: HSM / TPM-sealed file / sealed key file / inline env (dev)  │
│         ├─ per-account escrow wrap/unwrap                                        │
│         └─ public key derivation, audit                                          │
└──────────────────────────────────────────────────────────────────────────────────┘
                                   │
                          reverse proxy + TLS
                                   │
                                users
```

There is deliberately **no `recovery-kms` service in `docker-compose.yml` or the
Helm chart**. Earlier design notes sketched a separate KMS process/container;
this self-host profile folds it into the server to keep one deployable unit.
The trade-off is explicit: code running in the server process can invoke escrow
operations, so an HSM/TPM protects the key from export but does not by itself
separate “DB reader” from “KMS caller”. HSM policy, audit, least privilege, and
host hardening are the compensating controls. If you need process isolation,
that is a different deployment profile, not this one.

**Syncter upstream has no access to this instance.** The operator is the data
controller and, when Cloud Recovery is enabled, the escrow provider. Users must
trust the operator for provider-assisted recovery.

## Files

| File | Purpose |
|---|---|
| `docker-compose.yml` | One `syncter` service, loopback port 8080, `/data` volume, healthcheck, read-only root |
| `Dockerfile` | Multi-stage Go build (`golang:1.26-alpine` → `alpine:3.22`), non-root uid 10001 |
| `Dockerfile.dockerignore` | Keeps `.env`, backups, and data out of the Docker build context |
| `.env.example` | All configuration, with secret/KMS warnings |
| `backup.sh` | Stop, copy SQLite + KMS key, verify sizes/checksums, restart |
| `restore.sh` | Verify, stop, restore DB + key, fix ownership, start |
| `smoke.sh` | Health → signup → login → opaque-vault PUT/GET → recovery public key (404 tolerant) |
| `helm/syncter/` | Minimal Deployment/Service/PVC/Secret/ConfigMap/probes chart |

Build with BuildKit (modern Docker Compose does this by default) so
`Dockerfile.dockerignore` is honored and `.env`, `backups/`, and `data/` are not
sent to the build daemon. The legacy builder ignores that file; with it, the
repository-root `.dockerignore` still keeps the final image free of those paths,
but the context still contains them. The image builds for the host CPU
architecture; use Buildx if you need a multi-architecture image.

Requirements: Docker Engine + Compose v2, `openssl` for secrets, `curl` and
`jq` for smoke, a domain + TLS reverse proxy for production, and SMTP for
recovery email. The build uses the `restic-fork` submodule, so clone with
submodules or run `git submodule update --init --recursive` first.
HKDF/HPKE/HSM requirements are in
[`docs/cloud-recovery-escrow-spec.md`](../../docs/cloud-recovery-escrow-spec.md).

## Quickstart (single host, evaluation)

```bash
cd deploy/selfhost
cp .env.example .env
chmod 600 .env

# Generate each secret separately and paste it into .env. Do not reuse them.
openssl rand -base64 32        # JWT_SECRET
openssl rand -base64 32        # DATA_ENCRYPTION_KEY
openssl rand -base64 32        # RECOVERY_KMS_PRIVATE_KEY_B64 (dev-only, see KMS)

$EDITOR .env
```

Minimum values to change:

```dotenv
JWT_SECRET=<generated>
DATA_ENCRYPTION_KEY=<generated>
RECOVERY_KMS_PRIVATE_KEY_B64=<generated>
SYNC_SERVER_PUBLIC_URL=https://sync.example.com
INSTANCE_NAME="Example Syncter"
SMTP_HOST=smtp.example.com
SMTP_USER=...
SMTP_PASS=...
SMTP_FROM="Syncter <noreply@example.com>"
```

Leave `RECOVERY_KMS_KEY_FILE` empty for this inline quickstart. For a
file/HSM-backed key, set `RECOVERY_KMS_KEY_FILE` and leave
`RECOVERY_KMS_PRIVATE_KEY_B64` empty instead. Use exactly one key source.

Then:

```bash
docker compose up -d --build
docker compose ps
curl -fsS http://127.0.0.1:8080/api/v1/health
./smoke.sh
```

`smoke.sh` creates a real throwaway account (there is no delete endpoint). Use
`SMOKE_EMAIL`/`SMOKE_PASSWORD` to control it, or point it at a test instance.

The default bind is `127.0.0.1:8080`. Put a TLS reverse proxy on the same host,
or set `SYNCTER_HTTP_BIND=0.0.0.0` only behind a firewall. The inline KMS key in
this quickstart is **dev/small-install only**; move to HSM/TPM before enrolling
real users. See [KMS key ceremony](#kms-key-ceremony).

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
- Register OAuth redirect URIs against that origin (web uses the deployed
  origin, usually with a trailing `/`; native apps keep their own schemes).
- Set `TRUST_PROXY=true` only when a trusted proxy overwrites the forwarded
  headers. Never trust client-supplied forwarding headers directly.
- Do not expose port 8080 directly to the internet without TLS and a firewall.
- The current server reserves `TRUST_PROXY`; forwarded-header handling lands
  with the proxy-aware server change. Configure the proxy correctly now.

## SMTP and recovery email

Cloud Recovery uses an **8-digit email OTP, single-use, 10-minute expiry, 5
attempts**, plus the waiting period. No magic links. The OTP is not the vault
key; it authorizes a recovery request. See the escrow spec for the full flow.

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
- Test with a real recovery request after enabling Cloud Recovery for a test
  account. Confirm every device gets the notification and the cancel path works.
- Do not put OTPs, recovery links, escrow blobs, or keys in logs or tickets.
- If SMTP is down, Cloud Recovery fails closed. The recovery key / trusted
  device paths must remain usable.

The server sends OTP and verification email through these variables. In
`APP_ENV=dev/test` it logs codes instead of requiring SMTP; never use that mode
in production.

## KMS key ceremony

### Where the key lives

The recovery root key wraps per-account escrow keys. It must never appear in
source, Git, logs, crash dumps, or an unsealed database. Preferred backends,
from strongest to weakest:

1. **PKCS#11 HSM** (recommended): YubiHSM 2 for a small install, network HSM for
   production. Generate the root key inside the HSM; the private key is
   non-exportable. Grant only wrap/unwrap to the server workload. Back up the
   wrapped key with vendor tooling.
2. **TPM 2.0 sealed key**: seal the key file to the host TPM, unseal into a
   tmpfs/`/run` path at boot, and give the container `RECOVERY_KMS_KEY_FILE`
   pointing at that path. A typical pattern is `tpm2_createprimary` +
   `tpm2_create`/`tpm2_unseal` (or `systemd-creds encrypt --with-key=tpm2`),
   producing a sealed blob that is unsealed to `/run/syncter/recovery-kms.key`
   at boot. Never unseal it onto persistent disk. A disk snapshot alone must
   not reveal the key. Test recovery after a reboot and after a TPM clear.
3. **Sealed key file** (small install, explicitly accepted risk): `0600`, owned
   by uid 10001, on the `/data` volume or an encrypted host volume. Root on the
   host can read it; a disk snapshot can too. This is weaker than HSM/TPM and
   should be treated as dev/small-install.
4. **Inline `RECOVERY_KMS_PRIVATE_KEY_B64`** (dev-only): visible in `.env`,
   `docker inspect`, shell history, and any config backup. Use only to bring up
   a test instance.

The server reads `RECOVERY_KMS_PRIVATE_KEY_B64` first, then
`RECOVERY_KMS_KEY_FILE` (a base64 32-byte X25519 key). Use exactly one. Native
PKCS#11 is not built into the stock image; TPM sealing can unseal a key file at
boot and point `RECOVERY_KMS_KEY_FILE` at it. An HSM deployment needs a derived
image with the vendor module/library and device or network access.

### Ceremony

1. Choose the backend and a key ID/version (e.g. `recovery-root-2026-10`).
2. Generate the root key **inside** the HSM/TPM, or offline with a trusted
   machine. Never generate it on the public server with the service running.
3. Record the public key and key ID. The server derives the public key from the
   configured private key; fetch it from
   `/api/v1/recovery/kms/public-key` and compare fingerprints.
4. Place/wire the private key:
   - HSM: install the vendor PKCS#11 module and expose the device/socket to the
     container (example below); pass the PIN via a file/secret, not a command
     line.
   - TPM: seal the key and make the unsealed file available read-only at the
     configured path.
   - File: `install -m 0600 -o 10001 -g 10001 root.key /path/syncter/recovery-kms.key`.
5. The current policy is 24h default, 12–72h per account, snapshotted when a
   request is created. `RECOVERY_DELAY_*` variables are reserved for an
   instance-level policy; do not lower the minimum below 12h.
6. Start the server and verify `/api/v1/health`. When the recovery routes are
   present, fetch the public key and compare its fingerprint with the HSM/key
   ceremony record.
7. Enroll a test account, run a dry-run recovery, wait out the delay in the test
   environment, and verify audit events and notifications.
8. Back up the wrapped/ sealed key with vendor tooling. Store it separately from
   DB backups, test a restore, and document who can unseal it.
9. Rotate on a schedule and after any suspected compromise. Retain old key
   versions until every escrow blob has been re-wrapped.

Example HSM device mapping (only if the server build supports PKCS#11):

```yaml
# docker-compose.hsm.override.yml
services:
  syncter:
    devices:
      - /dev/bus/usb:/dev/bus/usb
    group_add:
      - "plugdev"
```

```bash
docker compose -f docker-compose.yml -f docker-compose.hsm.override.yml up -d
```

Do not add a second `recovery-kms` container to “fix” this; the server process
is the KMS.

### Failure behavior

- HSM/TPM unavailable → recovery fails closed. No key release.
- KMS key lost → enrolled escrow is unrecoverable. The recovery key/trusted
  device paths still work for users who kept them.
- DB restored without the matching key → escrow blobs are unreadable.
- `backup.sh --skip-kms` exists for non-exportable HSM/TPM keys; you must have a
  current vendor backup.

## Backup and restore

`backup.sh` stops the service for a consistent SQLite copy, copies the DB
(+ `-wal`/`-shm` if present) and the KMS key material, verifies the SQLite
header and sizes, writes `SHA256SUMS` + `manifest.txt`, restarts the service,
and leaves old backups alone.

```bash
./backup.sh
./backup.sh --keep-stopped     # leave it down for maintenance
./backup.sh --skip-kms         # HSM/TPM key backed up separately
```

Result:

```
backups/20261026T120000Z/
├── sync.db
├── recovery-kms.key       # or recovery-kms.key.b64 in dev env mode
├── SHA256SUMS
└── manifest.txt
```

Restore:

```bash
./restore.sh backups/20261026T120000Z
# interactive: type RESTORE
./restore.sh backups/20261026T120000Z --yes
./restore.sh backups/20261026T120000Z --yes --skip-kms
./restore.sh backups/20261026T120000Z --yes --no-start
```

The restore script verifies checksums, stops the service, copies into the
`/data` volume, fixes ownership to `10001:10001`, and starts it again. If the
backup contains only `recovery-kms.key.b64` (inline env mode), the script
refuses and asks you to restore `RECOVERY_KMS_PRIVATE_KEY_B64` into `.env`
manually, then run with `--skip-kms`.

If `DB_PATH` or `RECOVERY_KMS_KEY_FILE` is not the default, pass
`DB_PATH_IN_CONTAINER` / `KMS_KEY_FILE_IN_CONTAINER` to `backup.sh`. `restore.sh`
writes the database to `/data/sync.db` and the key to
`/data/secrets/recovery-kms.key`; for a custom path, use `--no-start` and place
the file yourself before starting the service.

Rules:

- Encrypt backups at rest and keep at least one copy off-host.
- Store the KMS key backup in a **different** failure domain from the DB
  backup. Together they can unwrap enrolled escrow.
- Run a restore drill quarterly on a separate host.
- `docker compose down -v` deletes the `syncter-data` volume. Never use `-v`
  unless you intend to destroy the database and key.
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
- SQLite and the in-process KMS are single-writer. Run exactly **one** replica;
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
ConfigMap with health probes and a read-only root filesystem. It deliberately
contains **no recovery-kms workload**.

```bash
kubectl create namespace syncter

kubectl -n syncter create secret generic syncter-secrets \
  --from-literal=JWT_SECRET="$(openssl rand -base64 32)" \
  --from-literal=DATA_ENCRYPTION_KEY="$(openssl rand -base64 32)" \
  --from-literal=SMTP_PASS='...' \
  --from-literal=RECOVERY_KMS_PRIVATE_KEY_B64=''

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
- For a key file, populate `/data/secrets/recovery-kms.key` in the PVC (e.g. a
  one-off Job or `kubectl cp`) before enabling recovery. The inline
  `RECOVERY_KMS_PRIVATE_KEY_B64` Secret key is dev/small-install only; if you
  use it, also set `config.RECOVERY_KMS_KEY_FILE=""` so the server has exactly
  one key source.
- The chart refuses `replicaCount != 1` and refuses to render without either an
  existing Secret or `secrets.create=true`.

## Operator responsibilities and support boundary

When you run this instance:

- You are the **data controller**, the **escrow provider**, and the operator of
  the KMS. You must publish your own recovery, retention, legal-access, and
  transparency policies.
- Syncter upstream does **not** have your KMS key, admin credentials, database,
  or a recovery backdoor. It cannot reset a user's password, shorten a recovery
  delay, or recover this instance's escrow. Do not promise otherwise.
- Users must trust **you** when they enable Cloud Recovery. They are accepting
  provider-assisted recovery, not zero knowledge. Keep the opt-in checkbox
  unchecked by default and record the consent version.
- Cloud Recovery is off by default. Accounts that never enroll remain
  end-to-end encrypted; the operator cannot decrypt their vault.
- Support is community/best-effort unless you have a separate paid agreement.
  No remote administration without explicit, documented consent.
- You are responsible for SMTP, TLS, HSM/TPM operations, backups, restore
  drills, key rotation, audit review, and incident response.
- Never bypass 2FA or the waiting period for a recovery request. A support
  person can cancel a suspicious request; they cannot shorten it.
- No Syncter Cloud calls are made for core functionality. The only expected
  outbound connections are your SMTP relay and any OAuth providers you
  configure. `TELEMETRY` is forced `off` in Compose and Helm.

## Current server gaps

- `RECOVERY_DELAY_*`, `TRUST_PROXY`, `TELEMETRY`, and `INSTANCE_NAME` are
  reserved instance-policy variables; the server currently uses fixed
  12–72h/default-24h bounds and does not emit telemetry.
- HSM/TPM (PKCS#11) custody is not built into the server binary. `RECOVERY_KMS_*`
  is a software X25519 key in process memory; treat it as a root secret, keep it
  out of `.env` in production, and plan an HSM/TPM-backed provider. A
  TPM-unsealed key file + `RECOVERY_KMS_KEY_FILE` is supported today.
- The embedded web UI is `placeholder.html` unless you separately build the
  Flutter `web_embedded` assets into `go/cmd/server/embedded_web`. The Dockerfile
  does not build Flutter and makes no CDN assumptions.
- Recovery audit writes are best-effort, not an external WORM log. Ship audit
  events to your SIEM if you need tamper evidence.
- Rate limits are per-process. Multi-replica deployments need edge limits and
  trusted proxy configuration (not yet implemented).
