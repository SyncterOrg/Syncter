# Syncter Design System

> The single source of truth for Syncter's visual language — color, typography,
> shape, components, and the principle behind every choice. All Flutter code in
> `frontend/lib/src/core/theme/` derives from this document.

**Version:** 1.0 · **Last updated:** 2026-06-19 · **Status:** canonical

---

## Overview

Syncter is an encrypted backup client (Flutter + Go + restic + rclone) that
ships across desktop, mobile, and web. The design language reflects the
audience — technical users (developers, sysadmins, homelab enthusiasts) who
want a tool that reads as **engineered, not marketed**. No glossy product
photography, no gradient heroes, no SaaS pricing tables. The interface should
feel like a piece of infrastructure you can trust with your data.

The system is **xAI-inspired at the brand layer** (near-black canvas,
white-outline pill buttons, the pill as the entire shape vocabulary) and
**deep-saturated in light mode** (warm off-white "engineering paper" surface,
deeper-than-Material-3 accents — never washed-out pastels). The brand is a
single canonical preset — `syncterMidnight` — implemented in
`frontend/lib/src/core/theme/app_theme.dart`.

**Key characteristics:**

- **One canvas per mode.** Dark: `#0A0A0A` near-black. Light: `#EDEAE3` warm
  off-white "engineering paper" — never pure white.
- **One shape language.** Pills (`9999px`) for every interactive element.
  Cards: `12px` rounded rectangles with `1px` hairline borders.
- **One typeface.** Inter for display + body (already bundled). JetBrains Mono
  for eyebrows, labels, and code.
- **One accent philosophy.** Restraint. Most of the screen is monochrome;
  color is reserved for state, status, and emphasis moments.
- **One logo.** A white-on-black "S" with two horizontal sync arrows. SVG
  source at `frontend/assets/brand/syncter-logo.svg`.

---

## Brand & Logo

### The Syncter Mark

The logo is an "S" — a stylized letterform with two horizontal arrows inset
into the strokes. Read literally, it says "**S**ync — there and back again**"
(the upper arrow points right, the lower arrow points left). It mirrors the
bidirectional nature of every backup-and-restore operation the product performs.

- **Files:**
  - SVG (preferred): `frontend/assets/brand/syncter-logo.svg` — vector, scales
    to any size without rasterization.
  - PNG (fallback): `frontend/assets/brand/syncter-logo.png` — 936×936 RGBA,
    white strokes on transparent background. Use when SVG is unavailable
    (legacy web favicon, some social platforms).
- **Tint rule:** the SVG ships in pure black. At runtime we apply a
  `ColorFilter.mode(...)` tint:
  - **Dark canvas** → mark rendered in `Colors.white` (`#FFFFFF`).
  - **Light canvas** → mark rendered in `#1A1A1A` (the light-mode `primary`).
- **Minimum size:** 16 × 16 px. Below that the arrow details disappear.
- **Clear space:** half the height of the "S" on every side.

### Wordmark

When the mark sits next to a label — desktop title bar, splash screen, marketing
collateral — use the `SYNCER` wordmark:

```
Inter · weight 500 · size 13 px · letter-spacing +8% (≈1.04 px at 13 px)
uppercase · color: canvas.onSurface
```

The wordmark is *always* followed by a `8 px` horizontal gap and sized to match
the mark's height. See `_AppBranding` in
`frontend/lib/src/core/widgets/desktop_title_bar.dart`.

---

## Colors

### Dark Mode (default)

A near-black canvas with white-outline pills. This is the canonical brand
surface and ships as the default for every fresh install.

| Token | Hex | Role |
|---|---|---|
| `surface` | `#0A0A0A` | Page canvas. The brand's signature near-black. |
| `surfaceContainerLow` | `#131316` | Subtle lifted surface — popovers, hover bg. |
| `surfaceContainer` | `#1A1C20` | Default card surface. |
| `surfaceContainerHigh` | `#23262B` | Nested card / hovered card. |
| `surfaceContainerHighest` | `#2D3138` | Highest elevation — modals, sheets. |
| `outlineVariant` | `#212327` | 1 px hairline borders. |
| `primary` | `#FFFFFF` | The brand's "color" — pill outlines, primary CTAs, all display text. |
| `onPrimary` | `#0A0A0A` | Text on `primary` (e.g. the white-filled Sign Up pill). |
| `secondary` | `#B8BCC2` | Secondary text, less-emphatic interactive elements. |
| `tertiary` | `#7DD3FC` | Sky-blue — used sparingly for emphasis / status. |
| `body` | `#DADBD0` | Long-form body copy. |
| `bodyMid` / `mute` | `#7D8187` | Captions, fine print, timestamps. |
| `error` | `#F87171` | Validation, destructive actions. |

### Light Mode (deep-saturated)

The xAI spec you adapted was dark-only. Syncter's light mode is the
deliberate inversion: **a warm off-white "engineering paper" canvas with
deep-saturated accents**. We never use pure `#FFFFFF` for the surface — it
reads as marketing-paper, not infrastructure-paper. The accents keep full
saturation even at light mode weight so the brand voice remains engineered,
not consumer-friendly.

| Token | Hex | Role |
|---|---|---|
| `surface` | `#EDEAE3` | Warm off-white canvas — explicitly NOT pure white. |
| `surfaceContainerLow` | `#F6F4EF` | Lifted surface — inputs, raised cards. |
| `surfaceContainer` | `#E4E0D8` | Default card surface — darker than surface. |
| `surfaceContainerHigh` | `#DAD5CB` | Nested card / hovered card. |
| `surfaceContainerHighest` | `#CFC9BD` | Highest elevation. |
| `outlineVariant` | `#8A8478` | 1 px hairline borders — must read on warm surface. |
| `primary` | `#1A1A1A` | Near-black. Pill outlines, primary CTAs, all display text. |
| `onPrimary` | `#FFFFFF` | Text on `primary`. |
| `secondary` | `#475569` | Cool slate — supporting text. |
| `tertiary` | `#1E40AF` | Deep blue — sparing emphasis. |
| `body` | `#1F2937` | Body copy. |
| `bodyMid` / `mute` | `#64748B` | Captions, fine print. |
| `error` | `#991B1B` | Deep red — saturated, never pastel. |

### Accent Palette (extended — for product illustrations + icon moments)

The base `primary/secondary/tertiary` triad above is what production code
should reach for. The extended palette below is reserved for **product
illustrations, status indicators, and accent moments inside the app**, never
for full-screen surfaces or large text. The values are the canonical "design
analysis" tokens inherited from the xAI aesthetic, with light-mode variants
chosen to keep full saturation (no washed-out pastels).

| Accent | Dark mode | Light mode | Use |
|---|---|---|---|
| Sunset (orange) | `#FF7A17` | `#B8430A` | Warm status, completion moments. |
| Sunset soft (peach) | `#FFC285` | `#D97706` | Hover state of sunset, illustration fills. |
| Dusk (deep purple) | `#7C3AED` | `#5B21B6` | Quiet emphasis, link hovers. |
| Twilight (violet) | `#C4B5FD` | `#6D28D9` | Active state of dusk, illustration accents. |
| Breeze (soft blue) | `#A0C3EC` | `#1E40AF` | Cooling emphasis, info-adjacent states. |
| Midnight (blue-black) | `#0D1726` | `#0F172A` | Backdrop tint behind product illustrations. |

### Semantic Status Colors

Used for success / warning / info / danger indicators (toasts, badges,
progress states). Independent of `colorScheme.error` so they stay readable
against any background.

| Role | Hex | Notes |
|---|---|---|
| `success` | `#3ED38C` | Mid-saturation green — works on both canvases. |
| `warning` | `#FFB454` | Amber — visible on warm surface too. |
| `info` | `#65C7FF` | Light blue — adjacent to `tertiary` in dark mode. |
| `danger` | uses `colorScheme.error` | Dynamic per mode. |

Each status color has a matching `*Surface` (the same color at α ≈ 0.18
in dark / 0.12 in light) for chip backgrounds and pill fills.

---

## Typography

### Font Family

Two faces carry the entire system:

1. **Inter** — display + body. Geometric sans, weight 400 default with
   500 / 700 variants available. Already bundled at
   `frontend/assets/fonts/inter/`.
2. **JetBrains Mono** — eyebrows, labels, code blocks. Already bundled at
   `frontend/assets/fonts/jetbrainsmono/`.

### Hierarchy

| Token | Size | Weight | Line height | Tracking | Use |
|---|---|---|---|---|---|
| `display-xl` | 32 px | 700 | 36 px | -0.6 px | Hero headlines. |
| `display-lg` | 28 px | 700 | 32 px | -0.5 px | Page titles. |
| `display-md` | 22 px | 700 | 28 px | -0.4 px | Section headlines. |
| `display-sm` | 18 px | 700 | 24 px | -0.3 px | Card cluster headings. |
| `display-xs` | 16 px | 700 | 22 px | -0.2 px | Inline display. |
| `body-lg` | 16 px | 500 | 24 px | -0.1 px | Lead paragraphs. |
| `body-md` | 14 px | 500 | 20 px | -0.05 px | Default body. |
| `body-sm` | 13 px | 500 | 18 px | 0 | Secondary body, table cells. |
| `label-lg` | 14 px | 700 | 20 px | +0.1 px | Button labels. |
| `label-md` | 12 px | 700 | 16 px | +0.12 px | Dense button labels. |
| `label-sm` | 11 px | 700 | 14 px | +0.16 px | Compact UI labels. |
| `caption-mono` | 12 px | 400 | 16 px | +1.4 px | Section eyebrow, UPPERCASE. |
| `caption-mono-sm` | 10 px | 400 | 14 px | +1.2 px | Small mono labels. |

### Principles

- **Display weight: 700.** Headlines earn emphasis through size and tracking,
  not through extra-bold weights we don't ship.
- **Negative tracking on display.** The xAI signature — `-0.6 px` at 32 px —
  gives the type a precise, gathered look. Reverting to neutral tracking
  loses the precision feel.
- **Inter for everything user-facing.** No second sans face, no display-only
  font. Restraint is part of the voice.
- **JetBrains Mono UPPERCASE for eyebrows.** Tracked positively (`+1.4 px`)
  so the mono reads as a code comment, not a marketing label.
- **Section structure.** Every section starts with a `caption-mono` eyebrow,
  then a `display-md` headline, then body content.

---

## Layout

### Spacing System

| Token | Value | Use |
|---|---|---|
| `xxs` | 2 px | Hairline gaps. |
| `xs` | 4 px | Icon-to-label gap. |
| `sm` | 8 px | Inline element gap. |
| `md` | 12 px | Component internal padding (dense). |
| `lg` | 16 px | Default gap between elements. |
| `xl` | 24 px | Card interior padding. |
| `2xl` | 32 px | Section interior padding. |
| `3xl` | 48 px | Hero / page top padding. |
| `4xl` | 64 px | Section breaks (desktop). |

### Grid & Container

- Marketing / landing content centres at ~1200 px.
- App shell uses an `EdgeInsets.symmetric(horizontal: 16)` rail on phone,
  24 on tablet, 32 on desktop.
- Card grid: 1-up on phone, 2-up on tablet, 3-up on desktop.

### Responsive Strategy

#### Breakpoints

| Name | Width | Key changes |
|---|---|---|
| Mobile | < 768 px | Hero scales `display-xl → display-md`; grids 1-up; hamburger nav. |
| Tablet | 768 – 1199 px | 2-up grids; full nav. |
| Desktop | ≥ 1200 px | 3-up grids; side rails; full nav; custom title bar. |

#### Touch Targets

Interactive elements render at least 44 × 44 px on touch surfaces.
Pill buttons naturally hit this when vertical padding is `lg` or more.

---

## Elevation & Depth

| Level | Treatment | Use |
|---|---|---|
| Level 0 — Flat | No shadow, no border. | Default page surface. |
| Level 1 — Hairline | `1px` solid `outlineVariant`. | Card chrome, pill outlines. |
| Level 2 — Glass | `BackdropFilter` blur 14 + tinted gradient border. | Modals, sheets, popovers over imagery. |

**There are no drop shadows.** Hairline borders carry all elevation cues.
Glassmorphism is reserved for true overlay surfaces (the desktop title bar,
the active settings panel, modals). Flat hairline cards do not get glass.

---

## Shapes

### Border Radius Scale

| Token | Value | Use |
|---|---|---|
| `none` | 0 px | Full-bleed bands, dividers. |
| `sm` | 12 px | Card chrome (the brand's `--radius` value). |
| `pill` | 9999 px | Every button — the brand's universal interactive shape. |
| `full` | 9999 px | Circular icon containers, avatars. |

The pill is the entire interactive vocabulary. Primary CTAs, secondary
actions, chips, toggles, status badges — they are all pills. The shape
itself signals "interactive" before any color or label does.

---

## Components

### Buttons

#### `button-primary` — white-filled pill

The rare filled CTA — used once or twice per screen at most.

- Background: `primary` (white in dark, near-black in light).
- Text: `onPrimary`.
- Border: `1px solid primary`.
- Shape: `pill` (9999 px).
- Padding: `xs lg` (4 px / 16 px).
- Typography: `label-lg` (14 / 700 / +0.1 px).
- Use for: "Sign in", "Create repository", "Run backup".

#### `button-outline-on-dark` — the canonical pill

Every non-primary CTA. The workhorse of the brand.

- Background: transparent.
- Text: `primary`.
- Border: `1px solid outlineVariant` at runtime opacity ~0.55.
- Shape: `pill`.
- Padding: `sm lg` (8 px / 16 px).
- Typography: `label-lg`.
- Use for: "Cancel", "Read more", "Switch", "Open".

#### `button-outline-sm` — dense variant

Same chrome as `button-outline-on-dark` with `xs md` (4 px / 12 px)
padding. Used inline in card clusters and table rows.

#### `button-icon-pill` — icon-only pill

- `40 × 40 px` square.
- `pill` shape.
- Centered icon, no label.
- Use for: toolbar actions, table-row overflow menus.

### Cards

#### `card-content` — default content card

- Background: `surfaceContainer`.
- Border: `1px solid outlineVariant` at opacity 0.45.
- Shape: `sm` (12 px).
- Padding: `xl` (24 px).
- Typography: `body-md`.

#### `card-feature-product` — feature card

Same chrome as `card-content`. Hosts an SVG illustration + `display-sm`
headline + `body-md` body + outline pill CTA. Used in marketing surfaces and
"what Syncter can do" panels.

#### `card-stat` — metric card

Tight `card-content` with a `caption-mono` eyebrow + `display-md` numeric
counter + `body-sm` delta caption. Used in dashboard / status panels.

### Inputs & Forms

#### `text-input`

- Background: `surfaceContainerLow`.
- Text: `onSurface`.
- Border: `1px solid outlineVariant` at opacity 0.55, `1.4px solid primary`
  when focused.
- Shape: `sm`.
- Padding: `md lg` (12 px / 16 px).
- Typography: `body-md`.

#### `text-area` — multi-line input

Same chrome as `text-input`, but with vertical-only padding scaling to
content (`lg 2xl` minimum).

#### `select-chip` — selectable chip

The pill shape, used for tag/option selection. Selected state: filled with
`primary.withValues(alpha: 0.15)`.

### Navigation

#### `nav-bar` — sticky top nav (mobile) / left rail (desktop)

- Background: `surface`.
- Text: `onSurface`.
- Padding: `md lg`.
- Border-bottom (mobile): `1px solid outlineVariant` at 0.42.

#### `nav-link` — link inside nav

- Text: `onSurface` at `mutedMedium` opacity (~0.72).
- Active state: `onSurface` at full opacity, `1.5px` bottom border in
  `primary`.

#### `footer`

- Background: `surface`.
- Text: `body` (lower-emphasis copy).
- Padding: `3xl xl`.

### Signature Components

#### `hero-band` — full-bleed hero

- Background: `surface`.
- Text: `onSurface`.
- Padding: `4xl xl`.
- Headline: `display-xl` (32 px / 700 / -0.6 px tracking).
- Preceded by a `caption-mono` eyebrow.

#### `content-band` — standard section

- Background: `surface`.
- Padding: `3xl xl`.
- Section headline: `display-md`.
- Preceded by a `caption-mono` eyebrow.

#### `eyebrow-mono` — the section label

The brand's signature label style. Always uppercase, always JetBrains Mono,
always tracked positively.

- Text: `onSurface`.
- Typography: `caption-mono` (12 / 400 / +1.4 px).

#### `divider-hairline`

`1px solid outlineVariant` at opacity 0.42.

#### `glass-card` — elevated surface

Backdrop blur 14 + tinted gradient border (primary at α 0.30 → 0.10 →
transparent). Used for desktop title bar, active settings panels, modals.

#### `pill` — primitive

The shape that everything interactive inherits from. Any focusable element
should reach for `pill` shape before considering other radii.

---

## Motion

| Token | Duration | Curve | Use |
|---|---|---|---|
| `instant` | 80 ms | `Curves.easeOut` | Color/opacity hover transitions. |
| `fast` | 160 ms | `Curves.easeOut` | Button press, chip selection. |
| `normal` | 240 ms | `Curves.easeInOut` | Card hover, surface elevation changes. |
| `slow` | 360 ms | `Curves.easeInOutCubic` | Modal open, page transitions. |

Never animate for longer than `slow`. Animation longer than 400 ms reads as
"loading", not "transitioning".

---

## Voice & Copy

- **Lower-case section eyebrows in code (`caption-mono` UPPERCASE in UI).**
  Eyebrow content is always UPPERCASE in rendered UI but written in
  sentence case in source.
- **Plain language.** "Run backup", not "Execute backup protocol". "Restore",
  not "Initiate restoration sequence".
- **Active voice.** "Backup complete" not "A backup has been completed".
- **Mono labels for state.** "READY" / "RUNNING" / "FAILED" — status badges
  in mono uppercase, body in sentence case.

---

## Do's and Don'ts

### Do

- Use the **pill** shape (`9999px`) on every interactive element. The pill is
  the brand.
- Set display headlines with **negative tracking**. The precision is the
  voice.
- Pair **Inter** (sentence case) with **JetBrains Mono UPPERCASE** (eyebrows,
  labels, metric counters).
- Use the **deep-saturated light mode** palette — never lighten accents to
  pastels. The brand reads as engineered in both modes.
- Reach for **`primary` first**, accents only when `primary` can't carry the
  meaning.
- Render the **logo as SVG** with `ColorFilter.mode(...)` tint — never bake
  color into a copy of the file.

### Don't

- Don't introduce a second preset. `syncterMidnight` is the system.
- Don't use display weights heavier than 700. We don't ship them.
- Don't use filled buttons broadly. Outline pills are the workhorse; filled
  pills are reserved for the single primary CTA per screen.
- Don't add drop shadows. Hairline borders + glassmorphism carry all
  elevation.
- Don't substitute Inter with a generic geometric sans without adjusting
  letter-spacing. The negative tracking is part of the brand.
- Don't use pure `#FFFFFF` as the light-mode surface. Use `#EDEAE3` (warm
  off-white). Pure white reads as marketing-paper.
- Don't introduce light pastels for the accent palette. Sunset stays
  `#B8430A` in light mode, dusk stays `#5B21B6`, etc.

---

## File Map

| Concern | File |
|---|---|
| Token definitions (single source) | `frontend/lib/src/core/theme/app_theme.dart` |
| Settings persistence | `frontend/lib/src/core/theme/appearance_settings.dart` |
| Glass surface widget | `frontend/lib/src/core/theme/glass_card.dart` |
| Custom title bar (logo integration) | `frontend/lib/src/core/widgets/desktop_title_bar.dart` |
| Settings UI | `frontend/lib/src/features/settings/presentation/settings_screen.dart` |
| Brand assets | `frontend/assets/brand/syncter-logo.svg` · `frontend/assets/brand/syncter-logo.png` |
| Fonts | `frontend/assets/fonts/inter/` · `frontend/assets/fonts/jetbrainsmono/` |
| Web PWA theme | `frontend/web/manifest.json` |

When updating the system, change `app_theme.dart` first, then mirror the
change in this document, then verify with `flutter analyze`.