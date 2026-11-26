# Syncter Design System

> Canonical visual language. All Flutter code in `frontend/lib/src/core/theme/`
> and `frontend/lib/src/core/widgets/quiet_ui.dart` derives from this document.

**Quiet.** One decision per screen. One surface. Colour only where it helps
recognition. Information only where it is needed.

**Version:** 3.0 · **Last updated:** 2026-10-24 · **Status:** canonical

---

## Principles

1. **One decision per screen.** A screen asks for one thing, then gets out of
   the way. Multi-step work becomes multiple pages, not a dense sheet.
2. **One surface.** No cards inside cards, no boxes around boxes. Lists are
   separated by hairlines; forms are fields on the canvas.
3. **Colour is recognition, not decoration.** The UI is monochrome except for
   brand/provider marks and five role icons (device, cloud, SFTP, SMB, WebDAV).
4. **Say it once.** No eyebrow + title + subtitle + helper + footer repeating
   the same idea. Helper text appears only where a mistake is costly.
5. **Whitespace does the grouping.** Space and type hierarchy replace borders,
   tiles, badges and background fills.
6. **Craft in the details.** One hairline weight, one radius family, optical
   icon sizes, and consistent baseline rhythm.

---

## Colour

Monochrome canvas and ink, exactly as v2:

| Token | Dark | Light | Role |
|---|---|---|---|
| `canvas` | `#000000` | `#FFFFFF` | Page background |
| `surface` | `#0A0A0A` | `#FAFAFA` | Rare grouped surface |
| `ink` | `#F5F5F5` | `#0A0A0A` | Primary text |
| `ink-muted` | 60% of ink | 60% of ink | Secondary text |
| `ink-subtle` (`quietSubtle`) | 55% of ink | 55% of ink | Hint text and section labels; AA in both themes |
| `ink-faint` (`quietFaint`) | 38% of ink | 38% of ink | Icons and chrome only — never text |
| `hairline` | 9% of ink | 9% of ink | Row separators, field and card borders |
| `danger` | `#C55454` | `#B94545` | Destructive only |

**Role icon colours** (icon fills only, never text or surfaces):

| Role | Start | End |
|---|---|---|
| device | `#7DB2FF` | `#3468E8` |
| cloud | `#8AD1FF` | `#2F7BF6` |
| sftp | `#5EEAD4` | `#0D9488` |
| smb | `#FBBF24` | `#F59E0B` |
| webdav | `#C4B5FD` | `#7C3AED` |

Provider marks (Google Drive, OneDrive, Dropbox, S3) ship as official SVGs in
`frontend/assets/icons/providers/` and are never recoloured. UI chrome icons
come from Lucide (`assets/icons/ui/`) and are always monochrome.

---

## Typography

One face for interface (`Inter`), one for the wordmark (`JetBrains Mono`).

| Token | Size / line / weight / tracking | Use |
|---|---|---|
| `display-hero` | 44 / 1.08 / 600 / −1.5 | First-run headline (38 on compact) |
| `display-page` | 30 / 1.16 / 600 / −1.2 | Page titles |
| `display-section` | 22 / 1.2 / 600 / −0.6 | Rare section headline |
| `title` | 16.5 / 1.2 / 600 / −0.35 | Row and card titles |
| `title-sm` | 15 / 1.2 / 600 | Provider rows |
| `body` | 15 / 1.45 / 400 | Lead copy |
| `body-sm` | 13 / 1.45 / 400 | Row subtitles, descriptions |
| `label` | 12.5 / 1.3 / 500 | Field labels, links |
| `label-xs` | 11.5 / 1.3 / 500 | Only necessary helper text |
| `wordmark` | 10 / 1 / 500 / +2.4 | `SYNCTER` |

Rules:

- Body text is **regular (400)** in both themes; the theme body weight is 400.
  Do not set whole paragraphs to 600.
- No uppercase eyebrows. The only tracked uppercase is the wordmark.
- Maximum three type sizes visible on a simple screen.

---

## Spacing & layout

Scale: `4 · 8 · 12 · 16 · 20 · 24 · 32 · 44 · 56 · 72`.

- Page content max width: **560** (focused flows) / **880** (two-door choice).
- Compact horizontal padding: **24**. Desktop: centred column, no outer padding.
- First-run top offset: 84 desktop / 52 compact.
- Section gap: 40–56. Field gap: 24. Row vertical padding: 20–22.

---

## Shape

| Token | Value | Use |
|---|---|---|
| `radius-field` | 12 | Inputs, buttons |
| `radius-card` | 16 | Only the two first-run choices and rare grouped panels |
| `radius-sheet` | 20 | Modal sheets (legacy flows only) |

No pills. No `999` radii except avatars.

---

## Components

### Page header

Back icon (Lucide 16, faint) + `Back` label 13; 32–44 below it the page title
(`display-page`) and at most one subtitle (`body-sm`). No AppBar, no eyebrow,
no icon tile.

### First run — two doors

Two equal choices on desktop, stacked on compact. Card: 1px hairline border,
radius 16, padding 24, min height 200. Colour icon 40, 20 gap, title 18,
one-line description 13, 20 gap, action label 13/600 + Lucide arrow 14. No
badges, no meta, no extra CTA inside the card.

A single quiet link below: `Connect an existing backup` (13/500, 78% ink).

### List row

Hairline top (and one bottom on the final row). 20–22 vertical padding.
Icon/logo 20–24, 16–18 gap, title 16.5, optional one-line subtitle 13, trailing
chevron 15 faint. Whole row tappable, 48dp minimum.

### Provider row

Logo 20 (official brand SVG) or role icon 20, name only. Group labels `Cloud`
and `Other` at 12/500/faint. No descriptions, filters or chips.

### Form

Label above field (`label`, muted), 8 gap, field 52 high, 1px hairline border,
radius 12, 15 horizontal padding, text 14. Password reveal uses the Lucide eye.
One helper line only when data loss is possible.

### Buttons

- Primary: white fill (dark) / black fill (light), 50 high, radius 12, label
  14/600, one per screen.
- Text link: 13/500, 78% ink, no underline.

### Empty / error states

Colour role icon or nothing, one title (`title`), one sentence (`body-sm`), one
action. No illustration tiles, no stacked cards.

---

## Motion

- Standard 160 ms, `Curves.easeOutCubic`; fast 90 ms for hover/press.
- Respect reduced motion: crossfade or instant.
- Do not animate layout on first paint.

---

## What NOT to do

- No badges, status pills or chips used as decoration.
- No icon tiles above headings or inside list rows.
- No uppercase eyebrows or letter-spaced marketing labels.
- No nested cards, no box-inside-box.
- No shadows on cards; hairlines only.
- No gradients, glass, or glows on surfaces.
- No more than one primary button per screen.
- No helper text repeating the title; no footer notes that repeat the form.
- No recolouring official brand marks.

---

## File map

| Concern | File |
|---|---|
| Tokens, palette, component themes | `frontend/lib/src/core/theme/app_theme.dart` |
| Quiet components (page, header, row, door, field, buttons) | `frontend/lib/src/core/widgets/quiet_ui.dart` |
| Role + brand icons | `frontend/lib/src/core/widgets/app_icons.dart` |
| First run | `frontend/lib/src/features/welcome/presentation/welcome_screen.dart` |
| Provider picker | `frontend/lib/src/features/connections/presentation/connect_screen.dart` |
| Icon assets + sources | `frontend/assets/icons/README.md` |
| Preview harness | `frontend/tool/design_preview/main.dart` |
