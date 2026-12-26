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
   (AES-GCM). This is one block, so the app limits the size of a file:
   100 MB on phones and 500 MB on computers. Fixed-size chunks would lift that.
4. Write the encrypted export to a Syncter relay (server object storage) or a
   recipient-owned repository.
5. Store only ciphertext and wrapped keys on the server.

### Account share

- Each device has its own X25519 key pair and publishes the public key.
- Wrap the share key for every device of the recipient.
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
A background worker starts with a closed vault. It opens the vault with the device
key, which the platform's secure storage keeps. On an iPhone that key is readable
from the first unlock after a restart, so a locked phone can back up.

### What was decided

- **Backups while the app is closed** have one architecture: the scheduler
  inside the engine — the code of `syncter daemon` — runs in the app's own
  process. There is no separate helper program.
- **Computers** keep a menu bar / notification area app: closing the window
  hides Syncter and says so once, and **Keep running in the menu bar** is on from
  the first start, with **Start at login** beside it in Settings.
  Login shows only the icon. After a crash the system starts Syncter again
  and the interrupted backup continues; Quit never restarts it.
  **Quit Syncter** stops everything and asks first while any job runs, with
  the job's name. Windows and Linux get system notifications from an
  existing library.
- **Phones** run the same scheduler while the app is open. While it is closed, the
  phone wakes a worker (`background_worker.dart`): on Android at most every 15
  minutes with a network, for up to nine minutes; on an iPhone as a processing task
  when iOS finds the phone idle. The worker opens the folders and the vault, tells
  the engine about the battery, the network and the file permission, and does what
  is due. Work that is cut off goes on at the next run. iPhone files that live only
  in iCloud are downloaded first. A scheduled backup that failed is named in a
  notification, at most once a day.
- **Work that runs when the person leaves the app** goes on. Android gets a
  foreground service of the type `dataSync` (`KeepRunningService.kt`) with the job in
  its notification. Only an open app can start it, and Android 15 stops it after six
  hours a day. An iPhone keeps its screen on while a job runs, and gives a short time
  after the app is left. Google Play asks for a declaration of this service type,
  with a video, before it accepts the app.
- **Not built:** on iOS 26, a backup that continues after the person leaves the app
  (`BGContinuedProcessingTask`). Runs that the phone starts by itself keep the limit
  of nine minutes.
- **The device key** needs no opt-in. Signing out of the account removes it.
  On Linux, Syncter never uses the system keyring: every value it would keep in
  secure storage (the device key, the sharing identity, the app lock) lives
  in a private 0600 file in Syncter's data folder,
  written atomically and never logged.

### Where this is written for users

[Backups while Syncter is closed](https://syncter.com/docs/consumer/background-backups/) in the
consumer docs, and the device key section of
[Security &amp; privacy](https://syncter.com/security/).

## VSS

The fork already has Windows VSS support. Remaining work is wiring
`UseFsSnapshot` through backup options and exposing it only on Windows with an
admin-privilege check. Requires a Windows build/test host.

## Docker matrix

`docker-compose.test.yml` provides moto S3, SFTP, and rclone WebDAV. On this
host the containers start but published ports are not reachable; validate on a
host with working Docker port forwarding.
