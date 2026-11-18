# Icons

## Provider marks (official shapes)

These are used only to identify the corresponding services. All marks remain
trademarks of their owners.

| File | Source | Owner |
|---|---|---|
| `providers/google-drive.svg` | [Wikimedia Commons: Google Drive icon (2020)](https://commons.wikimedia.org/wiki/File:Google_Drive_icon_(2020).svg) | Google LLC |
| `providers/onedrive.svg` | [Wikimedia Commons: Microsoft OneDrive Icon (2025–present)](https://commons.wikimedia.org/wiki/File:Microsoft_OneDrive_Icon_(2025_-_present).svg) | Microsoft Corporation |
| `providers/dropbox.svg` | [Wikimedia Commons: Dropbox Icon](https://commons.wikimedia.org/wiki/File:Dropbox_Icon.svg) | Dropbox, Inc. |
| `providers/s3.svg` | [Wikimedia Commons: Amazon S3 Logo](https://commons.wikimedia.org/wiki/File:Amazon-S3-Logo.svg) | Amazon.com, Inc. |

`providers/s3.svg` is derived from `amazon-s3.svg`: the original relies on CSS
classes for fills, which `flutter_svg` does not apply, so the fills are inlined.

## UI icons

`ui/*.svg` are from [Lucide](https://lucide.dev) (`lucide-static` v1.61.0),
licensed under the ISC License. They are tinted with `ColorFilter.mode(...,
BlendMode.srcIn)` at use sites and cover chrome only: arrows, chevrons, folder,
eye, and the tab-bar icons folder-open, hard-drive-upload, and settings.

## Colour icons

`ui-color/*.svg` are original Syncter assets, drawn in the Lucide 24px grid with
duotone fills. They are reserved for things where colour aids recognition:

| File | Used for |
|---|---|
| `laptop.svg` | “This Mac” |
| `cloud.svg` | “Cloud storage” |
| `server.svg` | SFTP |
| `share.svg` | SMB |
| `globe.svg` | WebDAV |

Protocol icons are intentionally distinct colours (teal/amber/purple) so the
provider list reads as a set rather than repeated grey glyphs.

## Adding a provider

1. Add the official SVG to `providers/` (keep the viewBox).
2. Add it to the list in `tool/design_preview/main.dart` and
   `pubspec.yaml` is already pointing at the directory.
3. Do not recolour official marks beyond inlining broken CSS; keep them
   recognisable.
