# Icons

## Provider marks (official shapes)

These are used only to identify the corresponding services. All marks remain
trademarks of their owners.

| File | Source | Owner |
|---|---|---|
| `providers/google-drive.svg` | [Wikimedia Commons: Google Drive icon (2020)](https://commons.wikimedia.org/wiki/File:Google_Drive_icon_(2020).svg) | Google LLC |
| `providers/onedrive.svg` | [Wikimedia Commons: Microsoft OneDrive Icon (2025–present)](https://commons.wikimedia.org/wiki/File:Microsoft_OneDrive_Icon_(2025_-_present).svg) | Microsoft Corporation |
| `providers/dropbox.svg` | [Wikimedia Commons: Dropbox Icon](https://commons.wikimedia.org/wiki/File:Dropbox_Icon.svg) | Dropbox, Inc. |
| `providers/amazon-s3.svg` | [Wikimedia Commons: Amazon S3 Logo](https://commons.wikimedia.org/wiki/File:Amazon-S3-Logo.svg) | Amazon.com, Inc. |
| `providers/cloudflare.svg`, `providers/backblaze.svg` | [Simple Icons](https://simpleicons.org) | Cloudflare, Inc.; Backblaze, Inc. |
| `providers/apple.svg`, `providers/github.svg` | [Simple Icons](https://simpleicons.org). Single-colour marks: tint them with the theme ink. | Apple Inc.; GitHub, Inc. |
| `providers/google.svg` | The "G" of the [Sign in with Google](https://developers.google.com/identity/branding-guidelines) button | Google LLC |
| `providers/microsoft.svg` | The four squares of the [Microsoft sign-in](https://learn.microsoft.com/entra/identity-platform/howto-add-branding-in-apps) button | Microsoft Corporation |

The `class` fills in the original `amazon-s3.svg` are inlined, because
`flutter_svg` does not read CSS and would draw the mark black.

## UI icons

`ui/*.svg` are from [Lucide](https://lucide.dev) (`lucide-static` v1.61.0),
licensed under the ISC License (`LICENSE-lucide.txt`). They are tinted with `ColorFilter.mode(...,
BlendMode.srcIn)` at use sites and cover chrome only: controls and navigation
glyphs such as arrows, chevrons, folder, eye, search, refresh, play, pause,
and the tab-bar icons folder-open, hard-drive-upload, and settings.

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

Protocol icons use the Screen tone role gradients (blue for cloud storage,
teal for SFTP, amber for SMB, violet for WebDAV) so the provider list reads as
a set rather than repeated grey glyphs.

## Adding a provider

1. Add the official SVG to `providers/` (keep the viewBox).
2. Add it to the list in `frontend/tool/design_preview/main.dart` and
   `pubspec.yaml` is already pointing at the directory.
3. Do not recolour official marks beyond inlining broken CSS; keep them
   recognisable.
