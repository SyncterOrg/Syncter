# Sharing and background sync — design decisions

## Sharing (account + public links)

### Constraint

A restic snapshot is encrypted with the repository key. A share cannot simply
point at repository blobs: recipients would need the repository password, which
would give them the whole repository.

### Required layer: share-content export

1. Generate a random 32-byte **share key**.
2. Restore or stream the selected snapshot/file through restic.
3. Re-encrypt the exported bytes with the share key (XChaCha20-Poly1305 or
   AES-GCM) in fixed-size chunks.
4. Write the encrypted export to a Syncter relay (server object storage) or a
   recipient-owned repository.
5. Store only ciphertext and wrapped keys on the server.

### Account share

- Wrap the share key with the recipient's X25519 public key.
- Server stores `{shareId, ownerId, recipientId, wrappedKey, metadata}`.
- Recipient unwraps with their private key and streams/decrypts.
- Revocation deletes the wrapped key and marks the share revoked.

### Public link

- Put the share key in the URL fragment (`#key=...`), never sent to the server.
- Server serves ciphertext only.
- Revocation invalidates the share ID; existing downloads cannot be recalled.
- Expiry is enforced server-side.

### Server schema

`shares`: id, owner_id, snapshot_id, file_path, kind (`account`/`public`),
recipient_id, wrapped_key, export_object_key, size, created_at, expires_at,
revoked_at.

### Required endpoints

- `POST /api/v1/shares`
- `GET /api/v1/shares`
- `DELETE /api/v1/shares/{id}`
- `GET /api/v1/shares/{id}/download` with Range
- `POST /api/v1/shares/{id}/complete` (owner uploads encrypted export)

This is **not implemented**.

## Mobile background sync

### Constraint

Folder sync encrypts destinations with rclone crypt keys stored in the vault.
Workmanager/BGTaskScheduler run a separate Flutter engine without the user's
unlocked vault. A background task cannot decrypt the destination.

### Options

1. **Metadata-only background** (safe, limited)
   - sync cloud pair/repository metadata and settings
   - no file transfer
2. **Background key in secure storage** (weaker)
   - store a wrapped background key in Keychain/Keystore
   - permits file sync after device first unlock
   - increases attack surface; requires explicit opt-in
3. **Foreground-only file sync** (current)
   - guaranteed behavior; no background file transfers

Recommended: implement option 1 now, make option 2 an explicit security setting,
never silently store the vault key.

`workmanager` was evaluated but the dependency was reverted because option 1
does not yet have a safe pair-metadata path independent of repository/vault
state.

## VSS

The fork already has Windows VSS support. Remaining work is wiring
`UseFsSnapshot` through backup options and exposing it only on Windows with an
admin-privilege check. Requires a Windows build/test host.

## Docker matrix

`docker-compose.test.yml` provides moto S3, SFTP, and rclone WebDAV. On this
host the containers start but published ports are not reachable; validate on a
host with working Docker port forwarding.
