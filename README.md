![Syncter](.github/banner.png)

[![CI](https://img.shields.io/github/actions/workflow/status/SyncterOrg/Syncter/main.yml?branch=main&label=ci)](https://github.com/SyncterOrg/Syncter/actions) [![Licence](https://img.shields.io/badge/licence-AGPL--3.0-blue)](LICENSE) [![Status](https://img.shields.io/badge/status-pre--release-orange)](CHANGELOG.md)

Syncter backs up your files, encrypted, to storage you already have: a folder, a NAS, Google Drive, OneDrive, Dropbox, or any S3 bucket. It puts an app and a command on top of [restic](https://github.com/restic/restic) and [rclone](https://github.com/rclone/rclone). Files are encrypted on your device before they are uploaded, and only what changed is sent.

> [!NOTE]
> Syncter is pre-release. There is no download yet, so you have to [build it](#build).

![The Backup screen on macOS](site/public/screens/desktop-backup-dark.webp)

## Features

- Restore a whole version, a folder, or one file, with a dry run first
- Browse, search and compare versions
- Folder sync: copy, mirror, move, or two-way, with conflict review
- Your backups as a drive in Finder, Explorer, or a Linux file manager
- Works without an account. With one, your devices share the same backups and settings
- Backups use restic's standard repository layout

## What runs where

| | Desktop | Mobile | Web |
|---|:---:|:---:|:---:|
| Back up to cloud storage | ✓ | ✓ | ✓ |
| Back up to a local folder | ✓ | ✓ | |
| Restore and browse versions | ✓ | ✓ | download only |
| Folder sync | ✓ | ✓ | |
| Share a file | ✓ | ✓ | |
| Drive in the file manager | ✓ | | |
| `syncter` command | ✓ | | |

## Quick start

```bash
git clone --recurse-submodules https://github.com/SyncterOrg/Syncter.git
cd Syncter/go && go build -o syncter ./cmd/syncter

./syncter vault init            # only where the app was never set up; save the key it prints
./syncter repo add --name Photos --path ~/Backups/photos --init
./syncter -r Photos backup ~/Pictures
./syncter -r Photos snapshots
./syncter -r Photos restore latest --target ~/restore
```

The app and the command share the same backups, so you can start in one and carry on in the other.

## Build

You need Go 1.26.12 or newer and the Flutter version in [`.flutter-version`](.flutter-version). From the same clone:

```bash
./regen_all.sh                  # Go engine and generated code
cd frontend && flutter run
```

Release builds, signing and the web targets are in [Build and run](docs/build-and-run.md).

## Documentation

- [Guides](https://syncter.com/docs/consumer/) for using the app
- [Command-line guide](https://syncter.com/docs/developer/cli-guide/) and [CLI reference](https://syncter.com/docs/developer/cli/)
- [Self-hosting the sync server](https://syncter.com/docs/developer/self-hosting/)
- [Architecture](docs/architecture.md)

## Contributing

Bug reports and pull requests are welcome. Read [CONTRIBUTING](CONTRIBUTING.md) first; contributions are accepted under the [CLA](CLA.md). Report security problems privately, as [SECURITY](SECURITY.md) says.

Syncter is funded by donations through [GitHub Sponsors](https://github.com/sponsors/Kallz02).

## Licence

[AGPL-3.0-only](LICENSE). The restic fork stays BSD-2-Clause. IP geolocation by [DB-IP](https://db-ip.com).
