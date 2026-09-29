# Syncter Design System

> The single source of truth for Syncter's visual language — color, typography,
> shape, components, and the principle behind every choice. All Flutter code in
> `frontend/lib/src/core/theme/` derives from this document.

**Pure monochrome. Clean. — premium cinema lobby menu.** Every pixel
engineered to stay out of the way. The interface is indistinguishable from the
content — a dark room (or a bright field of paper) where your data is the
projection.

**Version:** 2.0 · **Last updated:** 2026-07-11 · **Status:** canonical

---

## Overview

Syncter is an encrypted backup client (Flutter + Go + restic + rclone) that
ships across desktop, mobile, and web. As of v2.0 the design language commits
to a **monochrome** palette — no gradients on surfaces, no glass, no coloured
accent besides muted red (destructive only — `#C55454` on dark for 4.5:1 AA, `#B94545` on light). The
aesthetic reference is a premium cinema lobby menu: hairline borders, near-
seamless surfaces, sharp typography, and zero decorative effects.

The system is a single canonical preset — `syncterMono` — implemented in
`frontend/lib/src/core/theme/app_theme.dart`. **Two palettes ship under one
preset**: `dark` (pure black canvas, white accent) and `light` (pure white
canvas, black accent — the inversion). The user can pick System / Dark / Light
in Settings.

**Key characteristics:**

- **Two canvases.**
  - Dark: `#000000` (true black). Pixels off.
  - Light: `#ffffff` (true white). Engineering paper.
- **One shape language.** `12px` rounded rectangles for cards, `12px` for
  inputs and buttons. No pills.
- **One typeface.** General Sans (preferred), Inter (fallback, already bundled)
  for display + body. JetBrains Mono for eyebrows, labels, and code.
- **One accent philosophy.** Accent flips with canvas: white in dark, black in
  light. The only other "color" is muted red (destructive only) —
  `#C55454` on dark (lifted for 4.5:1 AA on black), `#B94545` on light.
- **One logo.** A "S" with two horizontal sync arrows. Tint flips with
  canvas: white on dark, black on light. SVG at
  `frontend/assets/brand/syncter-logo.svg`.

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
- **Tint rule:** the mark is always rendered in `Colors.white` (`#ffffff`).
  The canvas is pure black, so the mark is pure white.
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

## Tokens

The table below shows the **dark** palette (the canonical preset). The
**light** palette inverts each tier:

| CSS Token | Dark (noir) | Light (noir inverted) | Material mapping | Role |
|---|---|---|---|---|
| `--color-canvas` | `#000000` | `#FFFFFF` | `colorScheme.surface` | Page background. |
| `--color-surface` | `#070707` | `#FAFAFA` | `surfaceContainerLow` | Subtle lifted surface. |
| `--color-surface-2` | `#0E0E0E` | `#F0F0F0` | `surfaceContainer` | Default card surface. |
| `--color-elevated` | `#1A1A1A` | `#E0E0E0` | `surfaceContainerHigh` | Nested / hovered cards. |
| `--color-raised` | `#262626` | `#CFCFCF` | `surfaceContainerHighest` | Highest elevation — modals, sheets. |
| `--color-ink` | `#F5F5F5` | `#0A0A0A` | `colorScheme.onSurface` | Primary text. |
| `--color-ink-muted` | `#9A9A9A` | `#5A5A5A` | `onSurfaceVariant` | Secondary text, captions. |
| `--color-ink-subtle` | `#555555` | `#A8A8A8` | (custom `MonoTokens.inkSubtle`) | Disabled / tertiary text. |
| `--color-edge` | `rgba(255,255,255,0.08)` | `rgba(0,0,0,0.32)` | `outlineVariant` @ 8%/32% | Hairline borders (8% on dark, 32% on light). |
| `--color-edge-soft` | `rgba(255,255,255,0.03)` | `rgba(0,0,0,0.06)` | (custom `MonoTokens.edgeSoft`) | Dividers. |
| `--color-accent` | `#FFFFFF` | `#000000` | `colorScheme.primary` | Accent — pure white on dark, pure black on light. |
| `--color-accent-soft` | `rgba(255,255,255,0.10)` | `rgba(0,0,0,0.10)` | (custom `MonoTokens.accentSoft`) | Hover / selected fills. |
| `--color-danger` | `#C55454` | `#B94545` | `colorScheme.error` | Destructive actions (the one chromatic token; dark variant lifted so text clears 4.5:1 AA on black — light stays `#B94545`, 5.2:1 on white). |

**Note for Flutter devs:** The Material 3 color system maps CSS `--color-*`
tokens to `ColorScheme` properties via `AppPaletteVariant` (one per mode) and
`MonoTokens` (a `ThemeExtension` shared across both modes). Opaque base colors
live in the palette; alpha values are applied at the component level via
`.withValues(alpha: ...)`. The `MonoTokens` extension exposes alpha-baked
convenience variants (`edgeSoft`, `accentSoft`, `dangerSurface`) for direct
use; these flip with canvas.

### Per-mode palette values

**Dark variant** (default):

```
surface:                0xFF000000
surfaceContainerLow:    0xFF070707
surfaceContainer:       0xFF070707
surfaceContainerHigh:   0xFF0E0E0E
surfaceContainerHighest:0xFF1A1A1A
outlineVariant:         0xFF1F1F1F  (apply alpha 0.08 at use site)
primary:                0xFFFFFFFF
onSurface (ink):        0xFFF5F5F5
onSurfaceVariant:       0xFF9A9A9A
error:                  0xFFC55454  (dark lift for 4.5:1 AA on black)
```

**Light variant** (noir inversion):

```
surface:                0xFFFFFFFF
surfaceContainerLow:    0xFFFAFAFA
surfaceContainer:       0xFFF0F0F0
surfaceContainerHigh:   0xFFE0E0E0
surfaceContainerHighest:0xFFCFCFCF
outlineVariant:         0xFF1A1A1A  (apply alpha 0.08 at use site)
primary:                0xFF000000
onSurface (ink):        0xFF0A0A0A
onSurfaceVariant:       0xFF5A5A5A
error:                  0xFFB94545
```

---

## Typography

### Font Family

Two-and-a-half faces carry the system:

1. **General Sans** (preferred) — display + body. Sharp geometric sans. Not
   bundled; fallback is Inter (already bundled at
   `frontend/assets/fonts/inter/`).
2. **Inter** (fallback) — display + body. Already bundled, always available.
3. **JetBrains Mono** — eyebrows, labels, code blocks. Already bundled at
   `frontend/assets/fonts/jetbrainsmono/`.

### Hierarchy

| Token | Size | Weight | Line height | Tracking | Use |
|---|---|---|---|---|---|
| `display-xl` | 32 px | 700 | 36 px | -1.0 px | Hero headlines. |
| `display-lg` | 28 px | 700 | 32 px | -0.85 px | Page titles. |
| `display-md` | 22 px | 700 | 28 px | -0.7 px | Section headlines. |
| `display-sm` | 18 px | 700 | 24 px | -0.65 px | Card cluster headings. |
| `display-xs` | 16 px | 700 | 22 px | -0.55 px | Inline display. |
| `body-lg` | 16 px | 500 / 600 | 24 px | +0.02 px | Lead paragraphs. |
| `body-md` | 14 px | 500 / 600 | 20 px | +0.02 px | Default body. |
| `body-sm` | 13 px | 500 / 600 | 18 px | +0.02 px | Nav text, secondary body, table cells. |
| `label-lg` | 14 px | 700 | 20 px | +0.1 px | Button labels. |
| `label-md` | 12 px | 700 | 16 px | +0.12 px | Dense button labels. |
| `label-sm` | 11 px | 700 | 14 px | +0.16 px | Compact UI labels. |
| `caption-mono` | 13.5 px | 500 | 18 px | +0.14 px | Nav text (0.01em at 13.5px). |
| `caption-mono-sm` | 10 px | 400 | 14 px | +1.2 px | Small mono labels. |

### Principles

- **Display weight: 700.** Headlines earn emphasis through size and tracking,
  not through extra-bold weights we don't ship.
- **Negative tracking on display.** The precise gathered look: `-1.0 px` at
  32 px down to `-0.5 px` at 14 px.
- **General Sans preferred, Inter fallback.** Both are geometric; substitution
  preserves the character.
- **JetBrains Mono UPPERCASE for eyebrows.** Tracked positively so the mono
  reads as a code comment, not a marketing label.

---

## Components

### Buttons

#### `button-primary` — white-filled CTA

The rare filled CTA — used once or twice per screen at most.

- Background: `primary` (white `#ffffff`).
- Text: `onPrimary` (black `#000000`).
- Border: none.
- Shape: `12px` rounded rectangle.
- Padding: `horizontal: 18px, vertical: 14px`.
- Typography: `label-lg` (14 / 700 / +0.1 px).
- Elevation: `0` (flat).
- Use for: "Sign in", "Create repository", "Run backup".

#### `button-outline` — outline CTA

Every non-primary CTA.

- Background: transparent.
- Text: `primary` (white).
- Border: `1px solid outlineVariant` at 50% opacity.
- Shape: `12px` rounded rectangle.
- Padding: `horizontal: 18px, vertical: 14px`.
- Typography: `label-lg`.
- Elevation: `0`.
- Use for: "Cancel", "Open", "Switch".

#### `button-icon` — icon-only button

- Background: `surfaceContainerHigh` (`#0e0e0e`).
- Hover: `primary` at 8% opacity.
- Shape: `10px` rounded rectangle (container radius).
- Use for: toolbar actions, table-row overflow menus.

### Cards

#### `card-content` — default content card

- Background: `surface` (`#000000`).
- Border: `1px solid outlineVariant` at 8% opacity (= edge).
- Shape: `12px` rounded rectangle.
- Padding: `24px` (xl).
- Elevation: `0`. No shadow.
- Typography: `body-md`.

### Modals / Dialogs

- Background: `surface` (`#000000`).
- Border: `1px solid outlineVariant` at 6% opacity.
- Shape: `16px` rounded rectangle.
- Shadow: heavy black drop shadow. `BoxShadow(color: #000000, blurRadius: 80,
  offset: (0, 32))`.
- Elevation: `24` (drives shadow rendering).

### Nav Header

- Background: `surface` (`#000000`).
- Border-bottom: `1px solid outlineVariant` at 8% opacity.
- Text: `onSurface` (white) at body-sm (13.5 px).
- Nav letter-spacing: `0.01em`.

### Inputs & Forms

- Background: `surface` (`#000000`).
- Text: `onSurface`.
- Border: `1px solid outlineVariant` at 8% opacity; `1.4px solid primary`
  when focused.
- Shape: `12px` rounded rectangle.
- Padding: `horizontal: 16px, vertical: 16px`.
- Typography: `body-md`.

### Dividers

- Color: `outlineVariant` at 3% opacity (= edge-soft).
- Thickness: `1px`.

### Focus / Selection

- Focus ring: `primary` at 25% opacity.
- Chip selected: `primary` at 15% opacity.

---

## Shapes

### Border Radius Scale

| Token | Value | Use |
|---|---|---|
| `none` | 0 px | Full-bleed bands, dividers. |
| `sm` | 12 px | Card chrome, inputs, buttons. |
| `md` | 16 px | Dialogs / modals. |
| `container` | 10 px | Icon buttons, chips. |
| `full` | 9999 px | Circular icon containers, avatars. |

---

## What NOT to do

- **No `backdrop-filter` (glass).** The spec explicitly disallows backdrop
  blur. `glassBlurSigma` is `0.0` in every preset.
- **No decorative gradients.** `heroGradient` is solid `#000000` surface.
- **No colored accents beyond `#b94545` danger.** Success / warning / info are
  desaturated grays (`#9a9a9a`, `#cccccc`, `#ffffff`).
- **No decorative gradients.** The hero gradient is a solid canvas; surfaces are flat (no glows, no tints, no glass). Light mode is the inversion and is user-selectable (System / Dark / Light in Settings).
- **No drop shadows on cards.** Hairline borders carry all elevation cues at
  `0.08` alpha. Only modals get a heavy black shadow.
- **No filled buttons used broadly.** Outline is the workhorse; filled white
  is reserved for the single primary CTA per screen.

---

## Background

The background is a true `linear-gradient(180deg, <canvas> 0%, <canvas> 100%)`.
`<canvas>` is `#000` in dark mode and `#FFF` in light mode. It is truly a
no-gradient effect — pure monochrome from edge to edge. No gradient, no
texture, no pattern. The content is the surface.

---

## Mood

**Pure monochrome. Clean.** — premium cinema lobby menu. Every pixel
engineered to stay out of the way. The interface is indistinguishable from
the content — a dark room or a bright sheet of paper where your data is the
projection.

---

## Switching modes

The user can switch between Dark / Light / System at runtime via Settings →
Appearance → Theme mode (or via the Command Palette: `Switch to Dark Mode` /
`Switch to Light Mode`). The setting persists through `AppearanceSettings` in
the local DB.

1. `frontend/lib/src/core/theme/app_theme.dart` — single source of truth for
   tokens, palette variants, and component themes. Builds `AppThemeTokens` and
   `MonoTokens` ThemeExtensions.
2. `frontend/lib/src/core/theme/appearance_settings.dart` — persistence for
   the single preset (theme mode forced dark, ignored on read).
3. `frontend/lib/src/app.dart` — `darkTheme` only, `themeMode: ThemeMode.dark`.
4. `DESIGN.md` — this document. Version 2.0, status: canonical.
5. `frontend/assets/fonts/inter/` — Inter WOFF2 files (already bundled).
6. `frontend/assets/fonts/jetbrainsmono/` — JetBrains Mono WOFF2 files
   (already bundled).
7. `frontend/assets/brand/syncter-logo.svg` — SVG logo source (always
   rendered in `Colors.white`).

---

## File Map

| Concern | File |
|---|---|
| Token definitions (single source) | `frontend/lib/src/core/theme/app_theme.dart` |
| Settings persistence | `frontend/lib/src/core/theme/appearance_settings.dart` |
| Command palette (glass gated off; `glassBlurSigma` is 0.0) | `frontend/lib/src/core/widgets/command_palette.dart` |
| Custom title bar (logo integration) | `frontend/lib/src/core/widgets/desktop_title_bar.dart` |
| Settings UI | `frontend/lib/src/features/settings/presentation/settings_screen.dart` |
| Brand assets | `frontend/assets/brand/syncter-logo.svg` · `frontend/assets/brand/syncter-logo.png` |
| Fonts | `frontend/assets/fonts/inter/` · `frontend/assets/fonts/jetbrainsmono/` |
| Web PWA theme | `frontend/web/manifest.json` |

When updating the system, change `app_theme.dart` first, then mirror the
change in this document, then verify with `flutter analyze`.
