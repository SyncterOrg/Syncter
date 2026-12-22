# Performance

How every user action reaches storage, how to measure it against real
remotes, what was optimised, and where the remaining floor is.

## Measuring

The app harness is the reference: it drives the real app, signs in through
the app's own flows (production sync server, `https://api.syncter.com`) and
times what a user waits for. The engine harnesses run the app's own Go
library without the UI, for per-request traces and quick before/after
checks of Go changes.

| Harness | What it drives | Use it for |
| --- | --- | --- |
| `tool/perf/engine_bench.py` | The shipped Go FFI library through the same C exports and request JSON the app sends (Python `ctypes`, no Flutter) | Per-action engine time, request traces, before/after of Go changes |
| `tool/perf/app_perf.sh` | The real macOS app UI (`integration_test/perf_journey_test.dart`): sign in / connect, add location, first backup, back up again, Files tab, browse, open a large file, download a folder's files, back up edits, folder sync (first copy and unchanged), clean up | End-to-end time a user sees, app-side phases (connect, archive, finalize) |

### Remotes

- **Cloudflare R2** (`--target r2`): real cloud object storage. Credentials go
  in `~/.config/syncter-perf/r2.env` (mode 600, never committed); see
  `tool/perf/targets.env.example`. Use a bucket that holds nothing else:
  every run leaves a `perf-*` repository there.
- **MinIO and SFTP** (`--target minio`, `--target sftp`): the
  `go/tests/integration` Docker stack on a LAN host (`PERF_HOST`):

  ```bash
  docker compose -p syncter-perf -f go/tests/integration/docker-compose.yml up -d --build --wait minio sftp
  docker compose -p syncter-perf -f go/tests/integration/docker-compose.yml exec -T minio mc mb --ignore-existing local/syncter-perf
  ```

- **Google Drive and OneDrive** (`--target gdrive`, `--target onedrive`,
  app only): the journey signs in through the app's own Google Drive /
  OneDrive button, so the token comes from the app's OAuth client via the
  production sync server. The first run opens the browser for consent and
  waits up to 10 minutes; later runs reuse the connection that sign-in
  saved. Use a test account: every run leaves a `perf-app-*` repository and
  a `perf-app-*-sync` folder in the drive root.
- **Local disk** (`--target local`, engine only).

### Engine benchmark

```bash
cd go && CGO_ENABLED=1 go build -buildmode=c-shared -o /tmp/librestic_ffi.dylib ./cmd/ffi/ && cd ..
python3 tool/perf/engine_bench.py --target local,sftp,minio,r2 --runs 2 --lib /tmp/librestic_ffi.dylib
python3 tool/perf/engine_bench.py --target r2 --lib /tmp/librestic_ffi.dylib --baseline build/perf/engine-OLD.json
```

The dataset is deterministic and incompressible (`quick`: 1502 files, 30 MB;
`full`: 10 004 files, ~520 MB). Each run creates a fresh repository and times:
create location, open, first/unchanged/changed backup, list versions, version
summaries, browse, open a small and a large file, diff, stats, full restore,
forget, prune, check, an app relaunch (new process, warm disk cache), and a
folder sync copy. Results land in `build/perf/` (git-ignored).

Both benchmark scripts make a throwaway vault. Each run points
`SYNCTER_DATA_DIR` at a new temporary folder, creates a vault there with a
random key, and deletes the folder at the end. The relaunch step's new process
opens the same vault with that key, passed on its standard input. They never read or change the
app's vault, database or keychain entry, so nothing else changes for the
person running them.

Request trace: add `--debug` and send stderr to a file. Every storage request
is logged as `[storage-op] <kind> <path> <ms>` (debug logging only), and
`tool/perf/trace_summary.py` sums them per action:

```bash
python3 tool/perf/engine_bench.py --target r2 --debug --lib /tmp/librestic_ffi.dylib 2> trace.log
python3 tool/perf/trace_summary.py trace.log
```

### Scenario benchmark

`tool/perf/scenario_bench.py` runs realistic trees and the edits people make
after the first backup, reporting time, MB/s, bytes uploaded (dedup) and the
process's peak memory per step:

```bash
python3 tool/perf/scenario_bench.py --target sftp --scenario many-small,mixed,large
python3 tool/perf/scenario_bench.py --target r2 --scenario mixed --scale 0.3
python3 tool/perf/scenario_bench.py --target sftp --scenario large --rclone-option chunk_size=255k
```

| Scenario | Tree (scale 1) |
| --- | --- |
| `many-small` | 20,000 files, 64 B-64 KiB log-uniform (median ~2 KiB), 800 folders |
| `mixed` | 1,000 files: 85% 100 B-1 MiB, 14% 1-16 MiB, 1% 16-128 MiB (~1.6 GB) |
| `large` | 200 small files plus 512, 256 and 64 MiB files (~0.9 GB) |
| `huge` | one 2 GiB file plus 10 small ones |

Steps: first backup, unchanged backup, 1% edited + 50 new, 16 MiB appended
to the biggest file, 1 MiB changed in its middle, a folder renamed, 10%
deleted, list a folder, open the smallest and the biggest file, restore one
folder, restore everything, forget, prune, check, folder sync first copy and
unchanged. The R2 bucket `syncter-perf` expires objects after one day (a
lifecycle rule), which keeps repeated runs inside the free tier.

### App benchmark

```bash
tool/perf/app_perf.sh --target r2                 # debug build
tool/perf/app_perf.sh --target r2 --mode profile  # optimised build, no debug logging
tool/perf/app_perf.sh --target sftp --baseline build/perf/app-sftp-OLD.json
tool/perf/app_perf.sh --target sftp --mode profile --files 20000 --large-mib 128  # big tree
tool/perf/app_perf.sh --target gdrive --mode profile   # first run: approve the sign-in in the browser
tool/perf/app_perf.sh --target onedrive --mode profile
tool/perf/app_perf.sh --target onedrive --mode profile --rclone-log  # + rclone debug log (throttling, retries)
tool/perf/app_perf.sh --target onedrive --mode profile --go-trace    # + every storage request, timed
```

Logs from Go and rclone reach the run log only in profile mode: `flutter
test` (debug mode) does not forward the app's native output.

The journey runs on any install state (it creates or unlocks the integration
vault), adds a uniquely named location, and removes it from the app at the
end, even on failure (with its folder-sync pair and schedule, as "Remove
this backup" does). Only the native folder dialog is faked
(`FilePickerPlatform`), because the sandboxed app can read only folders the
user picked; the dataset is generated inside the app container. Backup
results also report how long the job spent in each phase the app shows.

`tool/perf/compare.py NEW.json OLD.json` compares any two result files.

## Action map

Every repository action goes Dart controller → `FFIRepository` (one shared
instance) → `FFIBridge` (`compute()` isolate) → Go export → `resticops` /
restic fork → `internal/backend` → `internal/adapter` → rclone.

| User action | Dart entry point | Go export | Storage requests (R2, after) |
| --- | --- | --- | --- |
| Add location (create) | `RepositorySetupController`, `OAuthController` → `initRepository` | `RcloneInitForBackup` | put config, put key, list snapshots, list keys; scrypt calibration (~3 s CPU) |
| Add location (connect existing) | same → `connect` + `check` | `RcloneConnect`, `ResticCheckAdvancedByBackup` | see open + check |
| Open a location (Files tab, dashboard) | `RepositoryBrowserController`, `repositorySnapshotsProvider` → `prepareRepository`, `listSnapshots`, `getSnapshotSummariesBatch` | `RclonePrepareRepositoryByBackup`, `RcloneListSnapshots`, `RcloneGetSnapshotSummariesBatchByBackup` | list keys, get key, scrypt (~0.5 s CPU), get config, list index, get index files |
| Back up now / scheduled backup | `BackupQueueController._runJob` → `backup`, `getBackupProgress` (500 ms poll), `getSnapshotSummariesBatch` | `RcloneBackupAdvancedByBackup`, `RcloneGetBackupProgress` | put lock, 200 ms wait, list locks ×2, list index, put data packs, put index, put snapshot, delete lock |
| Browse versions and folders | `SnapshotBrowserScreen` → `listDir` (Drift tree cache first) | `RcloneListDirByBackup` | none once open (tree packs in restic's disk cache) |
| Open / preview a file | `SnapshotBrowserScreen._openFile` → `extractFileWithProgress` | `RcloneExtractFileWithProgressByBackup` | get pack ranges (parallel when ≥ 2 MiB) |
| Download a selection / folder | `_extractSelected` → `extractSelection` | `RcloneExtractSelectionByBackup` | get pack ranges |
| Restore | `RestoreController` → `restore`, `restoreSnapshotToDirectory`, `extractSnapshotArchive`, `exportSnapshotArchive` | `RcloneRestoreAdvancedByBackup`, `RcloneExportSnapshotArchiveByBackup` | get packs (parallel ranges) |
| Compare versions | `SnapshotVersionController` → `diffSnapshots` | `RcloneDiffSnapshotsByBackup` | none once open |
| Forget versions | `SnapshotManageScreen`, `MaintenanceRunner` → `forgetSnapshots`, `forgetByPolicy` | `RcloneForgetSnapshotsByBackup`, `RcloneForgetByPolicyByBackup` | lock, list snapshots, delete snapshots |
| Rewrite a version | `SnapshotManageScreen` → `rewriteSnapshot` | `RcloneRewriteSnapshotByBackup` | lock, put tree/snapshot |
| Prune / check / repair / unlock | `RepositorySettingsScreen`, `MaintenanceRunner` | `ResticPruneAdvancedByBackup`, `ResticCheckAdvancedByBackup`, `ResticRepairIndexByBackup`, `ResticRepairSnapshotsByBackup`, `ResticUnlockByBackup` | lock, list packs, put/delete index and packs |
| Stats | `repositoryStatsProvider` → `getRepoStats` | `RcloneGetRepoStatsByBackup` | list snapshots |
| Copy to another location | `RepositorySettingsScreen` → `copySnapshots` | `ResticCopyByBackups`, `ResticCopyProgress` | reads source packs, writes target packs |
| Keys, layout upgrade, WebDAV, share link | `RepositorySettingsScreen`, `RcloneShareScreen` | `ResticListKeysByBackup`/`AddKey`/`RemoveKey`, `ResticUpgradeRepositoryLayoutByBackup`, `WebDAVStart`, `RclonePublicShareLink` | per action |
| Folder sync | `FolderSyncRunner` → `FFIBridge.syncStart` / `syncPoll` (500 ms) | `SyncStart`, `SyncPoll`, `SyncCancel` | rclone copy/sync/bisync (one PUT per new file) |

## What changed

| Change | Where | Effect (R2) |
| --- | --- | --- |
| Folder sync transfers by remote: object stores (S3/R2, B2, GCS, Azure, Swift) 64 transfers and 64 checkers; other HTTP remotes (OneDrive, Dropbox, WebDAV) 16/32; SFTP/SMB/FTP 16/8; Google Drive 4/8; half on phones. Multipart buffers are capped at 256 MiB (64 MiB on phones) with rclone's `max_buffer_memory` | `go/cmd/ffi/sync_manager.go` `syncTransfers`, `go/internal/rclone/fs.go` | R2: 1502 files 198-338 s → 38 s at 16, and 42 → 160 files/s at 64; SFTP 10k small files 13.0 → 9.2 s; big files stay at the link (11.5 MB/s R2) with 128 MB peak memory |
| S3 remotes skip rclone's HEAD after every upload (`no_head`; the ETag MD5 is still checked) and its HEAD on connect (root marked as a directory) | `go/internal/rclone/fs.go` | every upload −1 round trip; connect 242 ms → 0 |
| Large reads (≥ 2 MiB) fetch 1-4 MiB pieces in parallel (4 ahead, 2 on phones) on HTTP-based remotes; cold R2 objects stream at ~0.9 MB/s per connection | `go/internal/adapter/objects.go` | restore 10.5 s → 3.5 s; 8 MiB file 5.7 s → 2.9 s |
| Objects seen in listings, uploads and lookups are remembered, so reads and deletes skip the metadata request (HEAD on S3, lookup on Drive/OneDrive) | `go/internal/adapter/objects.go` | forget, prune, check, lock release −1 round trip per file |
| Open no longer lists keys before trying them (only to explain a failure), and looks up the config during key derivation | `go/internal/resticops/open.go` | open 2.7-2.9 s → 1.2-1.3 s (with the S3 and object-cache changes) |
| Opened repositories are parked (up to 3) when another one is connected or a backup job disconnects; reconnecting restores them | `go/cmd/ffi/repo_park.go` | back up again 3.8 s → 1.8 s; Files tab after a backup 1.1-2.9 s → 0.1-0.3 s |
| The backup's file count runs alongside archiving instead of before it | `go/cmd/ffi/backup_logic.go` | every source tree is walked once before uploads start, not twice |
| Dropbox repository connections commit each upload at once (`batch_mode=off`); folder sync keeps batching | `go/internal/rclone/fs.go` `NewRepositoryFS` | every lock, index and snapshot upload −500 ms (the batch idle wait) |

Fixes found while driving the app:

- restic wrote temporary packs to the inherited `TMPDIR`, which a sandboxed
  macOS app started from a shell cannot write (and where `TMPDIR` is unset,
  Go falls back to `/data/local/tmp` on Android, which apps cannot write). `SyncterConfigure` now takes `temp_dir`
  and the app passes its own temporary directory.
- A backup failed with "incomplete source data" when restic could not read a
  protected attribute (`com.apple.macl`) of a folder *above* the chosen
  folder (such as the home folder). Those warnings are now ignored; with
  warnings inside the chosen folders the version is saved and the backup
  completes with a warning.
- Debug FFI logs printed the repository password of every backup request.
  `_ffiLogCall` now masks secret-looking keys itself.
- A backup request names its repository. If another screen switched the
  shared connection in between, Go refuses with `CONNECTION_CHANGED` and the
  app reconnects and retries, instead of backing up into whichever
  repository happens to be connected.
- Folder sync to any remote failed. Encrypted pairs (all of them, by product
  decision) send the crypt remote with an empty path, and Go rejected it as
  "destination path is required"; the crypt remote's root is the chosen
  folder, so an empty path is now allowed for crypt only. Polling and
  cancelling then failed with "sync run not found": the bridge sent the run
  ID wrapped in JSON where Go takes the bare ID.
- Encrypted folder sync got the default transfer tier (16), because the
  crypt remote hid the storage behind it: encrypted Google Drive pairs ran 16
  transfers into Drive's ~2 files/s limit, S3 pairs only 16 instead of 64.
  The tier now follows crypt (and alias, chunker, compress, hasher) to the
  backend (`rclone.BackendType`).
- Any background account sync (at launch, on resume, every periodic
  interval) re-chose the landing tab and moved the user to Files. On desktop
  "resume" is every time the window regains focus. The landing tab is now
  chosen only when the main screen first appears.
- Every folder sync longer than ~30 s busy-polled: the poll back-off
  doubled its stored delay on every poll and only capped it when waiting,
  so after ~48 polls the 64-bit microsecond count overflowed and from poll
  60 on the delay was zero. The UI isolate then called `SyncPoll` and wrote
  the run row to the database back to back for the rest of the run (the
  app noticed the end of a OneDrive sync ~20 s late, its database queue
  full of writes). The delay is now capped where it is stored.
- Adding a Google Drive or OneDrive location more than an hour after
  signing in failed ("Backup setup failed"): the setup screen listed the
  drive's folders with the saved access token as is, and those last about
  an hour (the provider answered 401). It now refreshes the token through
  the sync server first (as the repository connection already did), saves
  it, and retries once if the provider still rejects it.
- On macOS a folder-sync pair's local folder was readable only until the
  app quit: the pair's folder picker kept no security-scoped bookmark (the
  backup pickers do), so scheduled and on-change syncs lost access after a
  relaunch.
- The Files view jumped back to the top whenever the version it shows
  changed, including "Latest version" moving on when a backup finished or
  a refresh found one while the user was in a folder. It now stays in that
  folder when the new version has it.
- Removing a location kept its backup schedule, so the scheduler queued
  backups for it that failed and retried three times. Removing a location
  now deletes its schedule, and a queued backup whose location is gone is
  dropped without retries.
- Choosing the folder twice quickly while adding a location started two
  setups ("already initialized") and updated a disposed controller.
- Sign-in logs printed the OAuth callback query, which carries the
  authorization code. They print the path only.
- Clean up on OneDrive sometimes stalled ~95 s. Its second lock attempt
  listed a lock the first operation was releasing, then read it from the
  object cache after it was gone. OneDrive answers that read with
  "itemNotFound: The resource could not be found.", which the not-found
  check did not recognise. restic took the error as transient and retried
  it with back-off for up to its 2-minute window. The check now knows the
  providers' wordings (case-insensitive "not_found", "notfound", "does not
  exist"). A failed read of a cached object also asks the backend once
  whether the file still exists: rclone's lookup reports a missing file
  the same way on every backend.
- With that stall gone, a second race showed: clean-up failed with
  "repository is already locked" by the app itself. The Backup settings
  screen lists the password keys under a shared lock, ~5-8 s on OneDrive,
  and prune's exclusive lock waited only 1 s for it. Every repository lock
  now waits up to 30 s (`client_adapter.RepositoryLockRetry`, in the restic
  fork) for a conflicting lock to go. That outlasts a short operation on a
  slow remote; a long backup elsewhere still makes prune fail, 30 s later.
- Opening an image whose thumbnail was still loading downloaded it twice
  at once, each copy at half speed: the thumbnail and the open are separate
  calls, and the extracted-file cache only helps once one has finished. A
  second request for a file that is being extracted now waits for that
  extraction (and turns its progress on, if it shows progress).
- Every read of a data pack looked the pack up first, even for the second
  range of the same pack (a file's blobs often lie in two or three separate
  ranges of one pack) and for packs read a minute earlier. Packs that are
  read or listed are now remembered in their own cache, apart from index,
  snapshot and lock files. Uploaded packs still are not.
- Opening a file read each pack's parts one after another: restic splits a
  pack read where the requested blobs are more than 1 MiB apart and streams
  the parts in turn. An 8 MiB image on OneDrive spent ~5 s on three parts
  of one pack. `ReadFileContent` now splits packs at the same gaps itself
  and reads all parts in parallel.
- The first backup after adding a location opened the repository again
  (list keys, decrypt one, read the config: ~3.8 s on OneDrive). It also
  created `locks`, the data parent, `index` and `snapshots` while it ran:
  rclone creates OneDrive and Drive folders one at a time, ~1.2 s each.
  Setup now hands its unlocked repository to the first backup, and creates
  those folders in the background once setup returns.

### Large trees and big files

| Change | Where | Effect |
| --- | --- | --- |
| Downloading or restoring a folder restored only the empty folder: the selection filter did not select anything inside a chosen folder | `go/internal/resticops/selection.go` (FFI and server) | folder downloads work (32 MB folder on SFTP: 0.56 s) |
| The Files tab (mosaic layout) built a card for every entry of a folder, and every image card queued a thumbnail download | `snapshot_browser_screen.dart` `_buildMosaic` | built lazily, two cards a row: folder with 667 files 377 → 133 ms; thumbnails download only for cards that are built, newest request first |
| SFTP repositories skip setting modification times (a `Chtimes` and a `stat` per uploaded file; restic never reads them) | `go/internal/rclone/fs.go` | one round trip less per uploaded pack, index, lock and snapshot |

Checked and left alone: `chunk_size=255k` on SFTP (no faster on this link;
opening a large file got slower), smaller restic packs (more objects for a
gain only on tiny backups).

### Reads, previews and responsiveness

| Change | Where | Effect |
| --- | --- | --- |
| One shared connection made safe: a fair lock lets short calls on the connected repository run together and makes a switch wait for them; `connectRepository` returns a handle bound to its repository | `core/ffi/connection_lock.dart`, `repository_transport.dart`, `repository.dart` `connectedHandle` | no more wrong-repository calls: SFTP Files tab after a backup 1.2 s → 0.15 s (two 1.1 s wrong-password retries gone) |
| Long operations (restore, prune, check, forget, rewrite, repair, unlock, keys, stats, version summaries, compare, opening a large file, downloads, exports, WebDAV) name their repository in the request and run on that repository's own Go connection, opened or parked, without the lock | `go/cmd/ffi/repo_target.go`, `core/ffi/repository_target.dart`, transport `_onOwnConnection` | a long call on one location no longer makes another wait (the Wasm build keeps the lock: one connection) |
| Version deletion, rewrite and compare connect to their own repository (they used whatever another screen connected last) | `snapshot_manage_screen.dart`, `snapshot_version_controller.dart` `snapshotDiff` | correct repository for destructive actions |
| Connecting, listing versions, loading a version, creating a location and folder-sync transfers run in background isolates | `core/ffi/bridge.dart` | the UI no longer freezes during SSH handshakes, Drive/OneDrive lookups, listings, key derivation or a whole sync |
| Opening a file streams it: blobs load in parallel within 16 MiB windows (two in flight) and are written in order | `go/internal/resticops/content.go` `ReadFileContent` (FFI and Wasm) | memory bounded by the window, not the file (a 2 GB video needed 2 GB); R2 8 MiB file 5.7 s → 1.5 s |
| Files with a repeated chunk open again | same | they failed with "overlapping blobs in pack" |
| Extracted files survive connection switches (keyed by snapshot ID) | `go/cmd/ffi/repo_park.go` | reopening a file after the dashboard switched does not download it again |
| Thumbnails: only images up to 8 MiB (bigger ones were downloaded and then discarded), 3 downloads at a time, decoded at tile size, kept in a 120-entry cache (a fixed cap stopped thumbnails after 12 images) | `snapshot_browser_screen.dart` | a 48 MP photo tile decodes to ~2 MB instead of 190 MB |
| Full-screen preview decodes at 1.5x the screen | `core/platform/bounded_image.dart` | same, for the preview |
| Backups always use the parent snapshot for change detection (it was only looked up with "skip if unchanged") | `go/cmd/ffi/backup_logic.go` | unchanged files are no longer re-read: 50k files 3.6 s → 2.0 s |
| After a backup only new folder listings are sent and stored | `backup_logic.go` `omitKnownTreeEntries`, `bridge.dart`, `repository_metadata_cache_service.dart` | 50k files: 10.8 MB → 0.9 MB per backup |
| The dashboard shows stored versions at once on the first load per run and checks the remote in the background | `repository_browser_controller.dart` | no wait on a connection per location at start |
| Recent files read the stored root listing | `recent_files_controller.dart` | no repository open (key derivation) to render the dashboard |
| Version summaries load at the backend's connection count (10, was 4) | `repository_helpers.go`, `cmd/wasm/helpers.go` | first load of many versions ~2.5x faster |
| Folder-sync status polls at 50 ms, doubling to 500 ms | `folder_sync_runner.dart` | short syncs report done ~0.4 s sooner |
| Removed fixed 400-500 ms pauses before OAuth sign-in and the Cloudflare token flow | `connect_controller.dart`, `oauth_controller.dart` | sign-in starts at once |

Two more bugs fixed on the way:

- When creating a Drive, OneDrive or Dropbox location, the folder name typed
  was ignored, so every location was called `restic-backups`.
- `MaintenanceRunner` (scheduled forget/prune/check) ran forget and prune on
  whatever repository was connected. It now acts on a handle connected to
  the named repository. It still has no callers: wiring it up starts
  automatic pruning for every location with a retention policy.
- The provider observer logged every state change in all builds, including
  release, and those logs carried repository passwords, access keys and
  tokens (`RepositoryConfig.toString`). It is now attached in debug builds
  only and masks secret fields.

## Results

Engine (`tool/perf/engine_bench.py`, median of 2 runs, MinIO 3; ms; 1502 files / 30 MB). MinIO and SFTP share a LAN host whose load varies, so compare them interleaved (`--lib` base vs new, alternating) before trusting a single batch:

| Action | R2 before | R2 after | MinIO before | MinIO after | SFTP before | SFTP after |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| init (create location) | 2,916 | 2,026 | 882 | 571 | 875 | 536 |
| prepare (open repo) | 2,662 | 1,179 | 1,309 | 498 | 881 | 500 |
| backup: first | 5,557 | 5,963 | 1,251 | 821 | 1,285 | 745 |
| backup: unchanged | 3,532 | 2,664 | 316 | 405 | 364 | 298 |
| backup: 15 files changed | 3,864 | 2,792 | 316 | 488 | 349 | 313 |
| list snapshots | 138 | 151 | 1 | 1 | 2 | 2 |
| extract: small file | 892 | 537 | 3 | 3 | 33 | 30 |
| extract: large file | 5,718 | 1,545 | 104 | 100 | 164 | 139 |
| restore: full snapshot | 10,516 | 3,208 | 630 | 454 | 736 | 465 |
| forget (keep last 1) | 3,119 | 2,299 | 228 | 244 | 225 | 226 |
| prune | 4,296 | 3,528 | 264 | 378 | 744 | 707 |
| check (metadata) | 1,933 | 1,710 | 229 | 259 | 235 | 241 |
| relaunch: connect | 242 | 0 | 3 | 0 | 25 | 26 |
| relaunch: prepare (open repo) | 2,864 | 1,369 | 816 | 513 | 774 | 569 |
| folder sync: copy first | 337,627 | 38,196 | 2,607 | 2,009 | 3,284 | 2,740 |
| folder sync: copy unchanged | 1,356 | 1,462 | 56 | 60 | 781 | 767 |

In that MinIO batch the backups and prune came out slower; base and new run
alternately against the same server gave the opposite (unchanged backup
286-317 → 273-294 ms, folder sync 2.5 s → 0.9 s), so the batch caught a busy
server.

Local disk is within run-to-run noise (interleaved runs: restore 192 → 184 ms,
unchanged backup 288 → 283 ms); its gains are the open path (relaunch open
523 → 316 ms).

App journey on R2 (`tool/perf/app_perf.sh`, debug build, ms). "Before" is the
same build before parking (it needs the temp-dir and parent-folder fixes to
back up at all):

| Action | Before | After |
| --- | ---: | ---: |
| Back up again, nothing changed (tap to done) | 3,798 | 1,752 |
| Files tab right after a backup (tap to list) | 1,074 | 132 |
| Open a folder | 1,440 | 132 |
| Open a subfolder (50 files) | 2,905 | 205 |
| Open an 8 MiB image (download + preview) | — | 1,290 |
| Add location (create on R2) | 4,376 | 5,293 |
| First backup, 30 MB (tap to done) | 6,465 | 6,842 |
| Back up again (SFTP) | 493 | 451 |
| Files tab after a backup (SFTP) | 1,209 | 154 |
| Open an 8 MiB image (SFTP) | 645 | 188 |

Profile build (`--mode profile`), latest code:

| Action | R2 | SFTP |
| --- | ---: | ---: |
| App start to unlocked shell | 4,007 | 4,032 |
| Add location | 5,373 | 3,769 |
| First backup, 30 MB | 6,600 | 868 |
| Back up again | 1,797 | 403 |
| Files tab / open folder / subfolder | 134 / 129 / 133 | 131 / 133 / 133 |
| Open an 8 MiB image | 1,468 | 267 |

First backups are upload-bound (~5 MB/s to R2 here) and vary ±15% run to
run. The app adds ~0.5 s per backup on top of the engine (job setup and the
500 ms progress poll); the post-backup steps take under 50 ms.

Scenario results (`scenario_bench.py`, ms unless noted; MB/s in brackets):

| Step | SFTP many-small 20k | SFTP mixed 1.6 GB | SFTP large 0.9 GB | R2 many-small 5k | R2 mixed 0.7 GB | R2 large 0.9 GB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| backup: first | 4,461 (43) | 33,528 (49) | 18,043 (49) | 10,319 (4.5) | 69,177 (10) | 78,275 (11) |
| backup: unchanged | 765 | 284 | 256 | 1,786 | 2,490 | 2,789 |
| backup: 1% edited + 50 new | 853 | 324 | 266 | 2,973 | 14,985 | 2,887 |
| backup: 16 MiB appended to biggest | | | 1,474 (19 MB up) | | | 6,115 (18 MB up) |
| backup: 1 MiB changed mid biggest | | | 1,172 (3 MB up) | | | 6,195 (1.4 MB up) |
| backup: folder renamed | 867 | 298 | 256 | 2,966 | 2,600 | 2,706 |
| open biggest file | 43 | 2,744 (49) | 7,777 (71) | 364 | 15,632 (8.5) | 62,023 (8.9) |
| restore everything | 4,227 (41) | 14,545 (93) | 10,429 (86) | 5,318 (8.1) | 75,750 (7.9) | 133,900 (6.7) |
| prune after 10% deleted | 2,811 | 7,053 | 269 | 8,273 | 29,034 | 3,416 |
| folder sync: first copy | 23,553 → 9.2 s per 10k* | 27,548 (49) | 18,595 (48) | 111,953 → 160 files/s* | 62,653 (9.5) | 77,440 (11.5) |

\* measured before the transfer changes; after them SFTP copies 10k small
files in 9.2 s and R2 160 files a second.

These numbers sit at the link: this LAN host takes ~47 MB/s up and ~85 MB/s
down whether through SFTP or MinIO over HTTP (raw SSH reads 83 MB/s), and
this R2 bucket serves cold objects at ~7.8 MB/s in total however many
streams read them. Editing a big file re-reads all of it (restic chunks the
whole file again) but uploads only the changed chunks. Peak memory stayed
under 0.9 GB for the bench process across all runs (2 GiB file locally:
backup ~350 MB; opening it streams).

App journey with 20,000 files on SFTP (profile build, 444 MB): first backup
10.0 s, unchanged 1.3 s, Files tab 131 ms, open a folder of 667 files 133 ms,
open a 128 MiB image 2.8 s.

## Cloud drives (Google Drive, OneDrive, Dropbox)

Measured through the app only: the journey signs in with the app's own
Google Drive / OneDrive button (production sync server), and every step is
a tap in the app.

OneDrive (personal account, profile build, 1502 files / 30 MB, ms). Before:
the first traced run on Dec 4; after: the same journey with the fixes in
"Fixes found while driving the app" (lock race, shared extraction, pack
cache, parallel pack parts, setup handing its repository to the first
backup):

| Action | Before | After |
| --- | ---: | ---: |
| App start to unlocked shell | 4,308 | 4,030 |
| Sign in (browser consent, first run only) | ~43,000 | — |
| Add location | 14,487 | 16,969 |
| First backup | 28,963 | 22,733 |
| Back up again, nothing changed | 5,721 | 5,136 |
| Back up 15 changed files | 12,532 | 13,067 |
| Files tab / open folder / subfolder | 108 / 118 / 114 | 130 / 134 / 136 |
| Open an 8 MiB image | 7,726 | 5,768 |
| Download 50 files | 1,806 | 1,239 |
| Folder sync: first copy (1507 files, encrypted) | 465,427 | 569,481 |
| Folder sync: again, nothing changed | 3,399 | 3,935 |
| Clean up | 115,337 | 15,067 |

Add location (14.5-22.5 s), folder sync (449-770 s) and the 15-file backup
(12.5-15.4 s) varied as much between runs with the same code: OneDrive's
latency and throttling changed over the day, and an iOS simulator and an
Android emulator loaded the Mac. None of the fixes touches them.

Where OneDrive's time goes (`--rclone-log`):

- **About 1 s per request** from here, and two requests per uploaded file:
  rclone creates an upload session (which also sets the modification time)
  and uploads into it. A single-request upload is no cheaper through
  rclone: it then sends a second request to set the modification time.
  Every backup writes a lock, packs, an index and a snapshot, so an
  unchanged backup costs ~5 s and adding a location ~17 s. Skipping the
  modification time for repository files (restic never reads it) would
  halve this, but needs a change inside rclone's OneDrive backend.
- **Reads are two round trips each**: rclone asks Graph for the file,
  which redirects to a pre-authorised download URL, then fetches that.
  Opening an 8 MiB image takes ~5.8 s (R2: 1.5 s). Reusing the download URL
  (valid about an hour) would save one round trip per read, again inside
  rclone's OneDrive backend.
- **Folder sync is throttled by OneDrive.** 16 transfers reach 2.5-4.5
  files a second (slower at first while the ~300 folders are created);
  after ~1,250 files OneDrive answers `activityLimitReached` with a 34-49 s
  `Retry-After`, and rclone pauses every transfer for it. First copies of
  the same 1502 files took 470-891 s across runs. Fewer transfers do not
  help: each file takes ~3.5 s per transfer slot (two requests plus folder
  creation), so 8 transfers cap at ~2.3 files a second even unthrottled,
  below the 2.7-3.2 measured at 16 with the pauses.

Google Drive: sign-in through the app works (~15 s with consent), then
every request fails with 403 `accessNotConfigured`: the Drive API is
disabled in the production Google OAuth project (see Known issues).

Rules the cloud drives share with the measured remotes:

- Reads and deletes of files the app listed, uploaded or read before skip
  rclone's lookup. On Drive and OneDrive that lookup is a query by name in
  the parent folder (~0.5 s on OneDrive), so this saves more than the HEAD
  it saves on S3. A file reported missing is forgotten again.
- Large reads use parallel ranges (both support HTTP range requests).
- Opened repositories are parked, so the per-connect folder-ID lookups and
  the unlock are not repeated.
- Folder sync: OneDrive and Dropbox get 16 transfers (Dropbox commits uploads
  in batches the size of `--transfers`, so more transfers mean fewer
  commits). Google Drive keeps 4: it accepts about 2 new files a second per
  user, and more transfers only collect rate-limit retries. Encrypted pairs
  get the tier of the storage behind the crypt remote.
- Dropbox repositories upload without batching (see above).

Watch out: Drive and OneDrive move deleted files to the trash / recycle bin,
where they still count against the quota. Prune and forget on those remotes
free space only when the trash is emptied (rclone `use_trash`; OneDrive has
no permanent-delete option for personal accounts).

## The floor

What is left is protocol or physics, not overhead:

- **Repository lock.** Every backup, forget, prune and check creates a lock
  file, waits 200 ms, lists locks twice and deletes the lock afterwards
  (restic's protocol for safe concurrent use). About 1 s per operation on R2.
- **Key derivation.** Unlocking runs scrypt with parameters calibrated when
  the repository was created (~0.5 s). Creating a location calibrates first
  (~3 s CPU).
- **Sequential commit.** A backup writes data packs, then the index, then the
  snapshot; each must be durable before the next (crash safety). ~3 PUTs of
  ~350 ms on R2.
- **Cold object reads.** R2 streams objects nobody read recently at ~0.9 MB/s
  per connection; parallel ranges reach ~3 MB/s. Recently read objects
  stream at 13-19 MB/s.

## Known issues

- Short calls (listing versions or a folder, opening a thumbnail, unlocking)
  still share Go's current connection through the lock, so they briefly
  wait while another location's short calls finish. They take milliseconds
  to a second; long operations no longer take part.
- One OneDrive run spent 126 s opening the 8 MiB image: one of its range
  reads hung for ~2 minutes with no error or retry logged, while the next
  step's reads were normal. It did not repeat in the next run. Each range
  read now has its own `[storage-op] range` trace to find such a stall.
- Folder bookmarks (macOS) are never forgotten: removing a location or a
  pair keeps the bookmarks of its folders, and startup tries to reopen every
  one (~4 ms each; 39 took 162 ms). Pruning has to keep bookmarks still
  used by a schedule, a local location, a pair, a queued job, or a folder on
  an unplugged drive (which fails to resolve just like a deleted one).
- The production Google OAuth project has the Drive API disabled: Google
  sign-in succeeds, then every Drive request fails with 403
  `accessNotConfigured`, which the app shows as "Something went wrong".
