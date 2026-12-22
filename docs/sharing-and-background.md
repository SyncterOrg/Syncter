# Sharing and background sync — design decisions

## Sharing (account + public links)

### Constraint

A restic snapshot is encrypted with the repository key. A share cannot simply
point at repository blobs: recipients would need the repository password, which
would give them the whole repository.

### Required layer: share-content export

1. Generate a random 32-byte **share key**.
2. Restore or stream the selected snapshot/file through restic.
3. Re-encrypt the exported bytes and the file's name with the share key
   (AES-GCM). Today this is one block, so the app limits the size of a file:
   100 MB on phones and 500 MB on computers. Fixed-size chunks would lift that.
4. Write the encrypted export to a Syncter relay (server object storage) or a
   recipient-owned repository.
5. Store only ciphertext and wrapped keys on the server.

### Account share

- Each device has its own X25519 key pair and publishes the public key.
- Wrap the share key for every device of the recipient. The first wrap is where
  apps that know only one key look for it.
- Server stores `{shareId, ownerId, recipientId, wrappedKey, metadata}`.
- Recipient unwraps with their private key and streams/decrypts.
- Revocation deletes the wrapped key and marks the share revoked.

### Public link

- Put the share key in the URL fragment (`#key=...`), never sent to the server.
- There is no web page that decrypts a share: the link is opened in Syncter.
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
- `PUT /api/v1/shares/{id}/content` (owner uploads the encrypted export)
- `PUT` and `GET /api/v1/shares/key` (publish a device's key, read a person's keys)

## Mobile background sync

### Constraint

Folder sync encrypts destinations with rclone crypt keys stored in the vault.
A background worker cannot read the user's unlocked vault, so it cannot decrypt
a destination on its own. This is why the background key exists: a copy of the
key Syncter needs, kept in the platform's secure storage, on by default.

### What was decided

- **Backups while the app is closed are built now, not later**, with one
  architecture: the scheduler inside the engine — the code of `syncter daemon` —
  runs in the app's own process. There is no separate helper program.
- **Computers** keep a menu bar / notification area app: closing the window
  hides Syncter and says so once, and **Keep running in the menu bar** is on from
  the first start, with **Start at login** beside it in Settings.
  Login shows only the icon. After a crash the system starts Syncter again
  and the interrupted backup continues; Quit never restarts it.
  **Quit Syncter** stops everything and asks first while any job runs, with
  the job's name. Windows and Linux get system notifications from an
  existing library.
- **Phones** take the short-run path: short background runs always, a
  longer run on Android only after **Allow background use**, with a progress
  notification, and on iOS 26 a backup the user started continues after
  they leave the app. iPhone files that live only in iCloud are downloaded first
  and a failed download is listed as skipped. Notification permission is
  asked after the first finished backup and again before the first long
  background run.
- **The background key** is on for everyone with no opt-in; turning it off
  lets the running backup finish, then wipes the key. There are no
  existing users, so the old opt-in path is removed rather than migrated.
  On Linux, Syncter never uses the system keyring: every value it would keep in
  secure storage (the background key, the sharing identity, backup defaults,
  repository config) lives in a private 0600 file in Syncter's data folder,
  written atomically and never logged. There is no notice; the Background sync
  key row reads "Kept in a private file on this device."

### Where this is written for users

[Backups while Syncter is closed](/docs/consumer/background-backups) in the
consumer docs, and the background key section of
[Security &amp; privacy](/security/).

## VSS

The fork already has Windows VSS support. Remaining work is wiring
`UseFsSnapshot` through backup options and exposing it only on Windows with an
admin-privilege check. Requires a Windows build/test host.

## Docker matrix

`docker-compose.test.yml` provides moto S3, SFTP, and rclone WebDAV. On this
host the containers start but published ports are not reachable; validate on a
host with working Docker port forwarding.
