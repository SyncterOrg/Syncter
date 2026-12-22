# Syncter

Syncter is a Flutter + Go backup client built around `restic` and `rclone`.
Backups are encrypted on your device and go to storage you own.

**Status:** pre-release. There is no download yet; build it from source.
[Website](https://syncter.com) · [Guides](https://syncter.com/docs/consumer/) ·
[Developer docs](https://syncter.com/docs/developer/) ·
[Privacy](https://syncter.com/privacy/)

It ships as:

- a native Flutter app for desktop and mobile
- a standalone web build backed by Go/Wasm for remote repository access
- an embedded web build served from the Go sync server

The project is local-first. Backup data access happens through the Go adapter, while the sync server is used for accounts, storage sign-in brokering, and the encrypted copies of keys and settings that signed-in devices share. The server cannot open those copies.

## What Syncter currently does

- Connect or create repositories for local storage and remote backends
- Run backups and restores in native builds
- Run browser-upload backups plus browser-safe restore and maintenance flows in standalone web for remote repositories
- Browse snapshots, inspect file trees, diff snapshots, forget snapshots, prune repositories, and extract files
- Connect Google Drive, OneDrive, and Dropbox with a browser sign-in, and Cloudflare R2 and other S3 storage with access keys
- Keep backups, storage logins, and settings the same on signed-in devices

## Runtime differences

- Native app:
  full backup, restore, local repositories, notifications, filesystem access
- Standalone web:
  remote repository browsing, browser-upload backup, browser restore downloads, and browser-safe maintenance for remote repositories, but no machine-local repository access
- Embedded web:
  the same browser workflow, delivered by the sync server; it opens no files or backups on the server's own disk

## Runtime coordination

- `AppRuntime` classifies the active variant.
- `RepositoryCapabilities` centralizes repository availability and backup/restore UI policy.
- `SelectedRepositorySessionFacade` centralizes selected or explicit repository resolution plus connect behavior.
- `FFIRepository` runs repository operations through the bridge (native FFI or Wasm).

## Repository layout

- [`frontend/`](frontend) Flutter application
- [`go/`](go) Go FFI layer, Wasm entrypoint, and sync server
- [`restic-fork/`](restic-fork) restic fork, a Git submodule
- [`docs/`](docs) current implementation docs

## Build entrypoints

Clone with the submodule; the engine does not build without it:

```bash
git clone --recurse-submodules https://github.com/SyncterOrg/Syncter.git
```

```bash
./build_variants.sh help
./build_variants.sh web-standalone
./build_variants.sh web-embedded-server
./build_variants.sh linux
./build_variants.sh android-apk
```

`./build_ffi.sh` builds the Go shared library and the web Wasm artifact.

## Command-line tool

The desktop builds ship a `syncter` CLI built from the same Go engine. It uses
the app's repositories and its encrypted vault.

Where it lives:

- macOS: `Syncter.app/Contents/Helpers/syncter`
- Linux: `<bundle>/bin/syncter`
- Windows: `<install dir>\bin\syncter.exe`

Put it on PATH: run `syncter install` (macOS/Linux; symlinks into
`/usr/local/bin` or `~/.local/bin`). On Windows, add the `bin` folder to PATH.

Build it alone:

```bash
cd go && go build -o syncter ./cmd/syncter
```

Examples:

```bash
syncter status
syncter repo list
syncter -r <repo> snapshots
syncter -r <repo> backup ~/Documents
syncter -r <repo> restore latest --target ~/restore --include ~/Documents/taxes
syncter -r <repo> export latest all.zip
syncter -r <repo> copy --to <other-repo>
syncter call --list
```

The vault opens with this computer's device key, so scripts need no password.

Settings and vault changes work while the app is open: both sides lock the
vault file, and the app reloads within a few seconds when the CLI writes.

Accounts, storage, files and shares work without the app too:

```bash
syncter account create --email <email>
syncter connection add sftp            # asks for the login
syncter connection add --with google   # signs in in the browser
syncter repo add --name Photos --path photos --connection <connection> --init
syncter files list
syncter files upload ~/report.pdf <folder-location>
syncter files transfers list
syncter share create ~/report.pdf      # prints a link
```

Folder sync pairs, backup policies and conflicts work without the app:

```bash
syncter connection list
syncter pair add Photos --from ~/Pictures --to <connection>:Photos --mode copy
syncter pair run Photos
syncter pair conflicts Photos
syncter pair resolve Photos <conflict> --keep local   # or --dismiss
syncter -r <repo> policy show
syncter -r <repo> policy set --trigger scheduled --schedule @daily --source ~/Documents
syncter -r <repo> policy set --auto-check --auto-cleanup --keep-daily 7
```

`--auto-cleanup` deletes old versions outside the keep counts on its next
run, so it asks for confirmation (skip with `--yes`).

Run scheduled backups and folder syncs without the app:

```bash
syncter daemon          # keeps running until Ctrl-C or SIGTERM
syncter daemon --once   # run due work once and exit (cron, systemd timers)
```

The daemon (and the app, when it holds the schedules) also:

- runs the weekly health check and the cleanup of old versions where a
  backup policy turns them on;
- backs up or syncs shortly after files change, for policies and pairs set
  to "File change" / `onChange` (not with `--once`);
- skips automatic runs on a low battery (below 20%, not charging) when the
  policy says so. "Wi-Fi only" waits only when the sole connection
  is cellular. Manual runs are never held back.

Pause, resume and cancel:

- Ctrl-C on `syncter backup` stops reading files, saves what was already
  uploaded and releases the repository lock. Run the same command again to
  resume: the uploaded data is reused.
- Ctrl-C stops every other long command the same way (`check`, `prune`,
  `restore`, `export`, `copy`, `rewrite`, `dump`, `repair`, `forget`, `diff`,
  `stats`, `call`): it releases the lock and exits 130. A second Ctrl-C exits at once.
- A killed or crashed backup cannot save its last uploads. `syncter check`
  reports the unused pack files it leaves as non-critical; `syncter prune`
  removes them.
- Stopping the daemon (Ctrl-C or SIGTERM) interrupts the running backup or
  sync. It is not counted as a failure, and resumes on the next start. A
  second Ctrl-C exits at once.
- `syncter jobs list` shows scheduled jobs.
- `syncter jobs pause <id>` pauses a queued or running job; `syncter jobs
  pause --all` pauses every queued or running job. A paused job resumes on
  the next app or daemon start, or at once with `syncter jobs resume <id>`
  (which also resumes a failed or dead job).
- `syncter jobs cancel <id>` drops a queued, running or paused job for good.
  It stops gracefully, never resumes, and the next backup still reuses the
  data already uploaded.
- The app has Pause, Resume and Cancel on its backup queue, and Pause,
  Resume and Cancel on restores and downloads. Cancel stays on health checks,
  cleanups, repairs, copies and version removal. A paused backup, restore or
  download resumes on the next launch; one cut short by quitting or a crash
  resumes too.

Failures that usually clear up on their own (network drops, sleep and wake,
a busy repository, an unplugged backup drive) retry with backoff for about
four hours. Others (wrong password, expired sign-in) stop after three tries.
A repository lock left by a crashed run is removed when restic can prove it
stale.

Only one process runs schedules: the daemon or the app, whichever holds
`scheduler.lock` in the data directory. The other skips scheduled work.

On a machine where the app was never set up, `syncter vault init` creates the
vault and the CLI creates the database on first use. Cloud sign-ins that are
about to expire are refreshed through the Syncter server and saved back.

## Canonical paths

- App repo path: `github.com/SyncterOrg/Syncter`
- Go module path: `github.com/SyncterOrg/Syncter/go`
- Restic fork target: `github.com/SyncterOrg/restic`

## Docs

- [Docs Index](docs/README.md)
- [Architecture](docs/architecture.md)
- [Build And Run](docs/build-and-run.md)
- [Sync Server](docs/sync-server.md)

## Licence

Syncter is licensed under the GNU Affero General Public License v3.0
(`SPDX-License-Identifier: AGPL-3.0-only`); see [LICENSE](LICENSE).
Copyright © 2026 SyncterOrg.

Bundled third-party code keeps its own licence:

- `restic-fork/`: BSD 2-Clause (see `restic-fork/LICENSE`)
- `forks/`: a patch for `appium-flutter-integration-driver`, which is MIT (see [`forks/README.md`](forks/README.md))
- Fonts Inter and JetBrains Mono: SIL Open Font License 1.1 (licence files beside the fonts)
- Icons: [Lucide](https://lucide.dev) (ISC) and the marks of the storage services, which belong to their owners (see [`frontend/assets/icons/README.md`](frontend/assets/icons/README.md))

Contributions are accepted under the
[Contributor License Agreement](CLA.md); see [CONTRIBUTING](CONTRIBUTING.md).
Report a security problem by mail, as [SECURITY](SECURITY.md) says.

## Credits

IP geolocation by DB-IP (https://db-ip.com).
