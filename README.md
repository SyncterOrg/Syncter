# Syncter

[![Licence: AGPL-3.0-only](https://img.shields.io/badge/licence-AGPL--3.0--only-1c1e26)](LICENSE)
[![Status: pre-release](https://img.shields.io/badge/status-pre--release-1c1e26)](CHANGELOG.md)
[![Sponsor on GitHub](https://img.shields.io/badge/sponsor-Kallz02-1c1e26?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/Kallz02)

Syncter is a Flutter + Go backup client built around `restic` and `rclone`.
Backups are encrypted on your device and go to storage you own.

**Status:** pre-release. There is no download yet; build it from source.
[Website](https://syncter.com) · [Guides](https://syncter.com/docs/consumer/) ·
[Developer docs](https://syncter.com/docs/developer/) ·
[Privacy](https://syncter.com/privacy/)

[Get help](SUPPORT.md) · [Contributing](CONTRIBUTING.md) ·
[Code of Conduct](CODE_OF_CONDUCT.md) · [Security](SECURITY.md) ·
[AI policy](AI_POLICY.md) · [Changelog](CHANGELOG.md)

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

```bash
cd go && go build -o syncter ./cmd/syncter
./syncter status
./syncter -r <repo> backup ~/Documents
```

- [Command-line guide](https://syncter.com/docs/developer/cli-guide/): install, examples, the daemon, pause and resume
- [CLI reference](https://syncter.com/docs/developer/cli/): every command and flag

## Canonical paths

- App repo path: `github.com/SyncterOrg/Syncter`
- Go module path: `github.com/SyncterOrg/Syncter/go`
- Restic fork target: `github.com/SyncterOrg/restic`

## Docs

- [Docs Index](docs/README.md)
- [Architecture](docs/architecture.md)
- [Build And Run](docs/build-and-run.md)
- [Sync Server](docs/sync-server.md)
- [Releasing](RELEASING.md)

## Support Syncter

Syncter is free and open source, and it is funded by donations. You can give
through [GitHub Sponsors](https://github.com/sponsors/Kallz02).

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
Report a security problem privately, as [SECURITY](SECURITY.md) says.

## Credits

IP geolocation by DB-IP (https://db-ip.com).
