# Performance

How every user action reaches storage, how to measure it against real
remotes, what keeps it fast, and where the remaining floor is.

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
| Add location (create) | `RepositorySetupController`, `SetupScreen` → `initRepository` | `RcloneInitForBackup` | put config, put key, list snapshots, list keys; scrypt calibration (~3 s CPU) |
| Add location (connect existing) | same → `connect` + `check` | `RcloneConnect`, `ResticCheckAdvancedByBackup` | see open + check |
| Open a location (Files tab, dashboard) | `repositorySnapshotsProvider` → `prepareRepository`, `listSnapshots`, `getSnapshotSummariesBatch` | `RclonePrepareRepositoryByBackup`, `RcloneListSnapshots`, `RcloneGetSnapshotSummariesBatchByBackup` | list keys, get key, scrypt (~0.5 s CPU), get config, list index, get index files |
| Back up now / scheduled backup | `BackupQueueController._runJob` → `backup`, `getBackupProgress` (500 ms poll), `getSnapshotSummariesBatch` | `RcloneBackupAdvancedByBackup`, `RcloneGetBackupProgress` | put lock, 200 ms wait, list locks ×2, list index, put data packs, put index, put snapshot, delete lock |
| Browse versions and folders | `SnapshotBrowserScreen` → `listDir` (Drift tree cache first) | `RcloneListDirByBackup` | none once open (tree packs in restic's disk cache) |
| Open / preview a file | `SnapshotBrowserScreen._openFile` → `extractFileWithProgress` | `RcloneExtractFileWithProgressByBackup` | get pack ranges (parallel when ≥ 2 MiB) |
| Download a selection / folder | `_extractSelected` → `extractSelection` | `RcloneExtractSelectionByBackup` | get pack ranges |
| Restore | `RestoreController` → `restore`, `restoreSnapshotToDirectory`, `extractSnapshotArchive`, `exportSnapshotArchive` | `RcloneRestoreAdvancedByBackup`, `RcloneExportSnapshotArchiveByBackup` | get packs (parallel ranges) |
| Compare versions | `snapshotDiffProvider` → `diffSnapshots` | `RcloneDiffSnapshotsByBackup` | none once open |
| Forget versions | `SnapshotManageScreen`, `MaintenanceRunner` → `forgetSnapshots`, `forgetByPolicy` | `RcloneForgetSnapshotsByBackup`, `RcloneForgetByPolicyByBackup` | lock, list snapshots, delete snapshots |
| Rewrite a version | `SnapshotManageScreen` → `rewriteSnapshot` | `RcloneRewriteSnapshotByBackup` | lock, put tree/snapshot |
| Prune / check / repair / unlock | `RepositorySettingsScreen`, `MaintenanceRunner` | `ResticPruneAdvancedByBackup`, `ResticCheckAdvancedByBackup`, `ResticRepairIndexByBackup`, `ResticRepairSnapshotsByBackup`, `ResticUnlockByBackup` | lock, list packs, put/delete index and packs |
| Stats | `repositoryStatsProvider` → `getRepoStats` | `RcloneGetRepoStatsByBackup` | list snapshots |
| Copy to another location | `RepositorySettingsScreen` → `copySnapshots` | `ResticCopyByBackups`, `ResticCopyProgress` | reads source packs, writes target packs |
| Keys, WebDAV, share link | `RepositorySettingsScreen`, `RcloneShareScreen` | `ResticListKeysByBackup`, `ResticAddKeyByBackup`, `ResticRemoveKeyByBackup`, `WebDAVStartByBackup`, `RclonePublicShareLink` | per action |
| Folder sync | `FolderSyncRunner` → `FFIBridge.startFolderSync` / `pollFolderSync` (50-500 ms) | `SyncStart`, `SyncPoll`, `SyncCancel` | rclone copy/sync/bisync (one PUT per new file) |

## What keeps it fast

### Storage

| Rule | Where | Why |
| --- | --- | --- |
| Folder sync transfers follow the remote: object stores (S3/R2, B2, GCS, Azure, Swift) 64 transfers and 64 checkers; other HTTP remotes (OneDrive, Dropbox, WebDAV) 16/32; SFTP/SMB/FTP 16/8; Google Drive 4/8; half on phones. An encrypted pair gets the tier of the storage behind the crypt remote (`rclone.BackendType`). Multipart buffers are capped at 256 MiB (64 MiB on phones) with rclone's `max_buffer_memory` | `go/internal/engine/sync_manager.go` `syncTransfers`, `go/internal/rclone/fs.go` | many small files wait for round trips, not for the link; big files stay at the link (11.5 MB/s R2) with 128 MB peak memory |
| S3 remotes skip rclone's HEAD after every upload (`no_head`; the ETag MD5 is still checked) and its HEAD on connect (root marked as a directory) | `go/internal/rclone/fs.go` | one round trip less per upload |
| SFTP repositories do not set modification times (a `Chtimes` and a `stat` per uploaded file; restic never reads them) | `go/internal/rclone/fs.go` | one round trip less per uploaded pack, index, lock and snapshot |
| Dropbox repository connections commit each upload at once (`batch_mode=off`); folder sync keeps batching | `go/internal/rclone/fs.go` `NewRepositoryFS` | a batch waits 500 ms for more files |
| Large reads (≥ 2 MiB) fetch 1-4 MiB pieces in parallel (4 ahead, 2 on phones) on HTTP-based remotes | `go/internal/adapter/objects.go` | cold R2 objects stream at ~0.9 MB/s per connection |
| Objects seen in listings, uploads and lookups are remembered, so reads and deletes skip the metadata request (HEAD on S3, lookup on Drive/OneDrive). Packs have their own cache, apart from index, snapshot and lock files | `go/internal/adapter/objects.go` | one round trip less per file |
| Open tries the known key first and lists keys only to explain a failure; the config is looked up during key derivation | `go/internal/resticops/open.go` | key derivation is ~0.5 s of CPU that hides a round trip |
| Opened repositories are parked (up to 3) when another one is connected or a backup job disconnects; reconnecting restores them. Setup hands its unlocked repository to the first backup and creates the storage folders in the background | `go/internal/engine/repo_park.go` | no second unlock; OneDrive and Drive create folders one at a time, ~1.2 s each |
| The backup's file count runs alongside archiving | `go/internal/engine/backup_logic.go` | every source tree is walked once before uploads start |
| Backups use the parent snapshot for change detection | `go/internal/engine/backup_logic.go` | unchanged files are not read again |

### Reads, previews and responsiveness

| Rule | Where | Why |
| --- | --- | --- |
| A fair lock lets short calls on the connected repository run together and makes a switch wait for them; `connectRepository` returns a handle bound to its repository | `core/ffi/connection_lock.dart`, `repository_transport.dart`, `repository.dart` `connectedHandle` | no call reaches the wrong repository |
| Long operations (restore, prune, check, forget, rewrite, repair, unlock, keys, stats, version summaries, compare, opening a large file, downloads, exports, WebDAV) name their repository in the request and run on that repository's own Go connection, opened or parked, without the lock | `go/internal/engine/repo_target.go`, `core/ffi/repository_target.dart`, transport `_onOwnConnection` | a long call on one location does not make another wait (the Wasm build keeps the lock: one connection) |
| Connecting, listing versions, loading a version, creating a location and folder-sync transfers run in background isolates | `core/ffi/bridge.dart` | the UI stays free during SSH handshakes, Drive/OneDrive lookups, listings and key derivation |
| Opening a file streams it: blobs load in parallel within 16 MiB windows (two in flight) and are written in order. A pack read is split where the wanted blobs are more than 1 MiB apart, and the parts are read in parallel | `go/internal/resticops/content.go` `ReadFileContent` (FFI and Wasm) | memory is bounded by the window, not the file |
| Extracted files are kept by snapshot ID and survive connection switches; a second request for a file that is being extracted waits for that extraction | `go/internal/engine/repo_park.go` | a file is downloaded once |
| Thumbnails: only images up to 8 MiB, 3 downloads at a time, newest request first, decoded at tile size, kept in a 120-entry cache. Cards are built lazily | `snapshot_browser_screen.dart` | a 48 MP photo tile decodes to ~2 MB instead of 190 MB |
| Full-screen preview decodes at 1.5x the screen | `core/platform/bounded_image.dart` | same, for the preview |
| After a backup only new folder listings are sent and stored | `backup_logic.go` `omitKnownTreeEntries`, `bridge.dart`, `repository_metadata_cache_service.dart` | 50k files: 0.9 MB per backup |
| The dashboard shows stored versions at once on the first load per run and checks the remote in the background; recent files read the stored root listing | `repository_browser_controller.dart`, `recent_files_controller.dart` | no wait on a connection per location at start |
| Version summaries load at the backend's connection count (10) | `repository_helpers.go`, `cmd/wasm/helpers.go` | many versions need many small reads |
| Folder-sync status polls at 50 ms, doubling to 500 ms | `folder_sync_runner.dart` | a short sync reports done at once |

### Things to keep in mind

- restic writes temporary packs. `SyncterConfigure` takes the app's own
  temporary directory (`temp_dir`), because an inherited `TMPDIR` can be a
  folder that a sandboxed macOS app or an Android app cannot write.
- A backup request names its repository. If another screen switched the
  shared connection in between, Go refuses with `CONNECTION_CHANGED` and the
  app reconnects and retries.
- A repository lock waits up to 30 s (`client_adapter.RepositoryLockRetry`, in
  the restic fork) for a conflicting lock to go. That outlasts a short
  operation on a slow remote; a long backup elsewhere still makes prune fail,
  30 s later.
- OneDrive answers a read of a deleted file with "itemNotFound: The resource
  could not be found.". The not-found check knows the providers' wordings, and
  a failed read of a cached object asks the backend once whether the file still
  exists; otherwise restic retries for up to its 2-minute window.
- `chunk_size=255k` on SFTP is no faster on this link and makes opening a large
  file slower. Smaller restic packs mean more objects for a gain only on tiny
  backups.

## Results

Engine (`tool/perf/engine_bench.py`, median of 2 runs, MinIO 3; ms; 1502 files / 30 MB). MinIO and SFTP share a LAN host whose load varies, so compare two builds interleaved (`--lib` one and the other, alternating) before trusting a single batch:

| Action | R2 | MinIO | SFTP |
| --- | ---: | ---: | ---: |
| init (create location) | 2,026 | 571 | 536 |
| prepare (open repo) | 1,179 | 498 | 500 |
| backup: first | 5,963 | 821 | 745 |
| backup: unchanged | 2,664 | 405 | 298 |
| backup: 15 files changed | 2,792 | 488 | 313 |
| list snapshots | 151 | 1 | 2 |
| extract: small file | 537 | 3 | 30 |
| extract: large file | 1,545 | 100 | 139 |
| restore: full snapshot | 3,208 | 454 | 465 |
| forget (keep last 1) | 2,299 | 244 | 226 |
| prune | 3,528 | 378 | 707 |
| check (metadata) | 1,710 | 259 | 241 |
| relaunch: connect | 0 | 0 | 26 |
| relaunch: prepare (open repo) | 1,369 | 513 | 569 |
| folder sync: copy first | 38,196 | 2,009 | 2,740 |
| folder sync: copy unchanged | 1,462 | 60 | 767 |

App journey (`tool/perf/app_perf.sh --mode profile`, ms):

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
| folder sync: first copy | 9.2 s per 10k files | 27,548 (49) | 18,595 (48) | 160 files a second | 62,653 (9.5) | 77,440 (11.5) |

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

OneDrive (personal account, profile build, 1502 files / 30 MB, ms):

| Action | Time |
| --- | ---: |
| App start to unlocked shell | 4,030 |
| Sign in (browser consent, first run only) | ~43,000 |
| Add location | 16,969 |
| First backup | 22,733 |
| Back up again, nothing changed | 5,136 |
| Back up 15 changed files | 13,067 |
| Files tab / open folder / subfolder | 130 / 134 / 136 |
| Open an 8 MiB image | 5,768 |
| Download 50 files | 1,239 |
| Folder sync: first copy (1507 files, encrypted) | 569,481 |
| Folder sync: again, nothing changed | 3,935 |
| Clean up | 15,067 |

Add location (14.5-22.5 s), folder sync (449-770 s) and the 15-file backup
(12.5-15.4 s) vary this much between runs with the same code: OneDrive's
latency and throttling change over the day.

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
  to a second; long operations take no part.
- One OneDrive run spent 126 s opening the 8 MiB image: one of its range
  reads hung for ~2 minutes with no error or retry logged, while the next
  step's reads were normal. It did not repeat in the next run. Each range
  read has its own `[storage-op] range` trace to find such a stall.
- Folder bookmarks (macOS) are never forgotten: removing a location or a
  pair keeps the bookmarks of its folders, and startup tries to reopen every
  one (~4 ms each; 39 took 162 ms). Pruning has to keep bookmarks still
  used by a schedule, a local location, a pair, a queued job, or a folder on
  an unplugged drive (which fails to resolve just like a deleted one).
- The production Google OAuth project has the Drive API disabled: Google
  sign-in succeeds, then every Drive request fails with 403
  `accessNotConfigured`, which the app shows as "Something went wrong".
