# Syncter Design System — Screen tone

> Canonical visual language. The Flutter implementation lives in
> `frontend/lib/src/core/theme/` and `frontend/lib/src/core/widgets/tone/`.
> The design source is kept outside this repository; the notes below name the
> screens and tokens it defines.

**Screen tone.** Halftone dots carry the identity: illustrations, icon
glows, button halos and the active-tab marker. Colour carries meaning
through seven role names. Jobs never block the screen. Every screen is drawn
in dark and light.

**Version:** 4.0 · **Last updated:** 2026-12-15 · **Status:** canonical

---

## Principles

1. **Jobs never block.** Work started on a screen shows inline where it began
   (N2). When the user leaves, it collapses into the activity pill (N1), a
   floating list (N1+) and the Activity screen (N3).
2. **Irreversible one-tap actions act at once and offer Undo.** A 5-second
   undo toast (A3) is the confirmation. Sheets collect input or review a
   choice before data changes; plain "are you sure?" prompts are not used.
   Where a loss is final and no Undo can be offered, the sheet's button is held
   instead of tapped (A1). Only these use it: delete account, delete workspace,
   `Delete forever` and `Recover and delete`.
3. **Colour is a role.** A colour always names the same kind of thing on every
   screen. Role colours appear on tiles, icons, progress and glows, not as
   decoration.
4. **Dots mark attention.** Halftone fields show the active tab, the active
   desktop rail item, live status, primary actions and illustration art.
5. **Surfaces are calm.** Hairline borders, flat cards and one floating
   surface style. Only floating surfaces carry a drop shadow; the tab bar,
   pill, toast and floating list also blur what is behind them.
6. **Plain words first.** Titles and labels use plain sentences. Backup names
   are the user's names, not technical identifiers.

---

## Colour tokens

Token values come from `MonoTokens` in
[`frontend/lib/src/core/theme/app_theme.dart`](frontend/lib/src/core/theme/app_theme.dart)
(`AppThemeBuilder._buildMonoTokens`). They mirror the `DARK` and `LIGHT`
tables in the design source. Roles come from `ToneRole` in
[`frontend/lib/src/core/widgets/tone/tone_tokens.dart`](frontend/lib/src/core/widgets/tone/tone_tokens.dart)
and `ROLE` in the design source.

### Base tokens

| Token | Dark | Light | Role |
|---|---|---|---|
| `canvas` | `#000000` | `#FFFFFF` | Page background |
| `surface` | `#0A0A0A` | `#FAFAFA` | Cards and controls |
| `raised` | `#151515` | `#F2F2F2` | Hover fills, chips, skeletons |
| `soft` | `#26262A` | `#EDEEF0` | Wells and inert fills |
| `ink` | `#F5F5F5` | `#0A0A0A` | Primary text |
| `inkMuted` | `#9A9A9A` | `#5A5A5A` | Secondary text |
| `inkSubtle` | `#555555` | `#A8A8A8` | Legacy subtle token |
| `edge` | `#141414` | `#A3A3A3` | Pre-blended hairline edge (8% white / 32% black) |
| `edgeSoft` | `#FFFFFF08` | `#0000000F` | Alpha-baked divider |
| `accent` | `#FFFFFF` | `#000000` | Strong neutral accent |
| `accentSoft` | 10% accent | 10% accent | Accent wash |
| `danger` | `#C55454` | `#B94545` | Errors and destructive actions |
| `line` | `#FFFFFF1A` | `#0A0A0A17` | Translucent hairline stroke on any surface |
| `track` | `#FFFFFF1F` | `#0A0A0A14` | Progress and slider track |
| `ok` | `#7FB79A` | `#3F8F69` | Healthy and success ink |
| `sheet` | `#0C0C0C` | `#FFFFFF` | Sheet and side-panel surface |
| `scrim` | `#000000B8` | `#0A0A0A47` | Modal scrim |
| `tab` | `#0F0F0FE6` | `#FFFFFFEB` | Floating surfaces: tab bar, pill, toast, list |
| `tabActive` | `#FFFFFF17` | `#0A0A0A0D` | Active-tab wash |
| `floatShadow` | `#00000099` | `#0A0A0A1F` | Floating shadow: offset 0/16, blur 40, spread −12 |
| `subtle` | `#878787` | `#787878` | Section-label and hint ink |
| `muted` | `#939393` | `#6C6C6C` | Body secondary ink |
| `faint` | `#5D5D5D` | `#A2A2A2` | Disabled and placeholder ink |

### Role colours

A role has a start colour for the dark canvas and an end colour for the light
canvas. `ToneRole.accent(brightness)` picks the canvas value; `ToneRole.gradient`
runs start to end, top-left to bottom-right. Two exceptions keep text at 4.5:1:
amber's accent on the light canvas is `#A84E08`, and buttons use
`ToneRole.buttonGradient`, the same hues darkened for a white label.

| Role | Dark start | Light end | Meaning in the app |
|---|---|---|---|
| `device` | `#7DB2FF` | `#3468E8` | Device work, focused fields, active tab and rail, primary actions |
| `cloud` | `#8AD1FF` | `#2F7BF6` | Backups and cloud storage |
| `green` | `#6EE7B7` | `#059669` | Success and healthy states |
| `amber` | `#FCD34D` | `#F59E0B` | Warnings, paused jobs, offline and conflicts |
| `violet` | `#C4B5FD` | `#7C3AED` | Sync jobs, folder sync and sync progress |
| `rose` | `#FDA4AF` | `#E11D48` | Errors, danger and destructive actions |
| `teal` | `#5EEAD4` | `#0D9488` | Recovery and restore work |

Provider marks ship as official SVGs in `frontend/assets/icons/providers/` and
are never recoloured, apart from the one-colour marks (Apple, GitHub), which take
the ink colour. Provider tiles sit on a neutral raised tile (dark) or
white tile (light) with a hairline border. Monochrome chrome icons come from
Lucide in `frontend/assets/icons/ui/` and are tinted at the use site.

Theme switching follows the system theme on a new install. A saved choice
(`System`, `Light`, `Dark`) stays. The controller and storage live in
[`frontend/lib/src/core/theme/appearance_settings.dart`](frontend/lib/src/core/theme/appearance_settings.dart),
and `MyApp` in [`frontend/lib/src/app.dart`](frontend/lib/src/app.dart) maps
`ThemeMode` to the light and dark `ThemeData`.

---

## Typography

Inter carries the interface. JetBrains Mono carries section labels, button
labels and the tracked wordmark. The type scale is `ToneText` in
[`frontend/lib/src/core/widgets/tone/tone_tokens.dart`](frontend/lib/src/core/widgets/tone/tone_tokens.dart).
The design styles are created from the `TYPE_SCALE` table in
the design source.

| Style | Size / line / weight / tracking | Use |
|---|---|---|
| `toneTabTitle` | 32 / 36 / 700 / −1.0 | Tab-root title |
| `tonePushedTitle` | 28 / 32 / 700 / −0.9 | Pushed screen title |
| `toneCardTitle` | 22 / 28 / 600 / −0.5 | Status and empty-state card title |
| `toneSheetTitle` | 20 / 26 / 600 / −0.4 | Sheet and empty-state title |
| `toneRowTitle` | 15 / 20 / 600 / 0 | List-row title |
| `toneBody` | 13.5 / 20 / 400 / 0 | Body copy |
| `toneCaption` | 11.5 / 16 / 400 / 0 | Captions and metadata |
| `toneSectionLabel` | 10.5 mono / 14 / 500 / +1.6 | Uppercase section label |
| `toneButtonLabel` | 11.5 mono / 16 / 500 / +1.4 | Uppercase button and toast action label |

The Material text ladder in `AppTypographyProfile.buildTextTheme`
(`frontend/lib/src/core/theme/app_theme.dart`) stays aligned to the same
family: displays at 32 / 28 / 22 / 18 / 16 in weight 700, body at 16 / 14 / 13
in weight 400 with 1.43 line height, and labels at 14 / 12 / 11 in weight 700.

Rules:

- Uppercase appears only in mono section labels, button labels and the
  wordmark.
- Long text wraps to 2–3 lines, then ellipsizes. Labels must not cut off at
  320 px with 1.3× text.
- Side-by-side actions stack vertically when they do not fit
  (`ToneButtonPair`, `frontend/lib/src/core/widgets/tone/tone_button_pair.dart`).

---

## Radius and spacing

`ToneRadius` in `frontend/lib/src/core/widgets/tone/tone_tokens.dart`:

| Token | Value | Use |
|---|---|---|
| `control` | 12 | Inputs, buttons, segmented controls, tiles in forms |
| `card` | 16 | Cards, grouped rows, status cards |
| `floating` | 20 | Popovers and menus |
| `sheet` | 28 | Bottom sheets |
| `pill` | 29 | Activity pill |
| `tile(size)` | 28% of size | Role tiles |

The floating tab bar uses radius 32 on a 64 px bar; the activity list uses
radius 24; toasts use radius 18; banners use radius 14.

`ToneSpace`: `4 · 8 · 12 · 16 · 24 · 32 · 40 · 48`.

- Phone pages use a 24 px gutter. Desktop content inset and the rail are
  described under Desktop layout.
- Compact pages centre a column (common max width 560 or 760). Wide screens
  use wider columns (for example 1200 for Sync home and Activity) with a
  400 px sidebar column where the boards draw one. That column needs a window
  of 1100 px or more (`toneTwoColumnBreakpoint`).

---

## Components

Component implementations live in `frontend/lib/src/core/widgets/tone/`.
The corresponding design boards are on page `01 · Design system`

### Build a new screen

- Start from `QuietPage` (`quiet_ui.dart`): 24 px phone gutters and 48 px
  desktop inset. Tab roots use `context.toneTabTitle` (32 / 700).
- Put the route in its tab's nested navigator. Pushed routes use
  `TonePushedHeader` (`tone_pushed_header.dart`) or
  `TonePushedActionHeader`
  (`features/dashboard/presentation/tone_pushed_action_header.dart`) for a
  trailing action.
- Group content in `ToneCard` / `ToneGroupCard` (`tone_card.dart`) and
  `ToneListRow` (`tone_row.dart`). Use `ToneGlowCard` only for a status card.
- Actions: one primary `ToneButton` beside a secondary or quiet action through
  `ToneButtonPair` (`tone_button_pair.dart`). Pick the role colour from
  `ToneRole` (`tone_tokens.dart`).
- Empty or error state: `ToneEmptyState` (`tone_banner.dart`). Inline
  condition: `ToneBanner`. A one-tap irreversible action acts at once and
  calls `showUndoToast` (`tone_toast.dart`). A transient result calls
  `showToneToast`.
- Input: `ToneField` (`tone_field.dart`) inside `showToneSheet`
  (`tone_sheet.dart`). Review a change before it runs with `showReviewSheet`.
- Long work: show N2 progress inline with `InlineJobRegistration`
  (`inline_jobs.dart`); register a job in `ActivityJobs`
  (`activity_jobs.dart`) so it appears in the pill after the user leaves.
- Check 44 px hit areas (`ToneTapTarget`, `tone_tap_target.dart`), 1.3× text
  at 320 px, and both themes.

### B7e buttons

File: `frontend/lib/src/core/widgets/tone/tone_button.dart`.

- Four kinds: `primary`, `secondary`, `danger` and `quiet`.
- Height 50 px, or 40 px with `compact`. Radius 12. Uppercase 11.5 mono label
  with an optional 16 px leading glyph.
- Primary carries `ToneRole.buttonGradient` and danger a danger-derived gradient;
  both use a white label at 4.5:1 or more. Secondary is transparent with a hairline outline and
  ink label. Quiet is a muted text action.
- Primary, danger and secondary draw a dotted halo (`HalftoneKind.buttonHalo`,
  `halftone_painter.dart`) that reaches 22 px beyond the button and is clipped
  out of the button body.
- Disabled primary and danger buttons draw flat in `raised` with `faint` ink
  and no halo. A disabled secondary keeps its hairline outline; a disabled
  quiet stays text only.
- Busy buttons keep their label and show an 18 px `ToneLoader` at the right
  edge (`loading: true`). Form fields stay undimmed and stay read-only while
  busy.
- `ToneButtonPair` places two actions side by side and stacks them when the
  labels do not fit; the primary action goes first.
- `ToneHoldButton` (`tone_hold_button.dart`) is hold to confirm (A1): a danger
  tint that fills over 1500 ms while the pointer, Enter or Space is down. Its
  label reads `Hold to …`. Letting go early, or moving off it, drains the fill in
  160 ms and does nothing.

### I3 icons and R1 tiles

File: `frontend/lib/src/core/widgets/tone/tone_icon.dart`.

- `ToneIcon` draws a Lucide glyph over a tight role-coloured dot spot in the
  role accent (style I3). The glyph fills 80% of the box. The spot is a pool
  of dots, not a shadow. Use it for standalone icons: empty states, list
  headers and rows without a role tile.
- `ToneTile` is the R1 role tile: a role gradient square with a white dot
  highlight in the top-left corner and a white glyph. Its radius is 28% of its
  size. A provider tile is neutral with a hairline border and the official
  provider SVG.
- The sign-in row under **or continue with** has one 56 px square for each provider:
  the 24 px mark, a hairline border and 16 px between them. Apple wants its mark at the
  same size as the others.
- `ToneBadge` is a count disc in ink with a 2 px canvas ring.
- Icons in `QuietGlyph` / `QuietIcon` come from `assets/icons/ui/`; role icons
  in `assets/icons/ui-color/` use the same role colours.

### Rows, cards and fields

Files: `tone_row.dart`, `tone_card.dart`, `tone_section_header.dart`,
`tone_pushed_header.dart`, `tone_field.dart`, `tone_toggle.dart`,
`tone_toggle_row.dart`, `tone_checkbox.dart`, `tone_choice_chip.dart`,
`tone_segmented.dart`, `tone_select_field.dart`, `tone_steps.dart` and
`tone_code_input.dart`.

- `ToneCard`, `ToneGroupCard` / `ToneGroup` are in `tone_card.dart`;
  `ToneListRow` is in `tone_row.dart`; `ToneSectionHeader` and
  `ToneSectionLabel` are in `tone_section_header.dart`. Empty and error states use
  `ToneEmptyState` in `tone_banner.dart`: H3 art, a `toneSheetTitle`, a
  `toneBody` line, a primary `ToneButton` and an optional secondary text
  action.
- `ToneField` (`tone_field.dart`): a 12.5 / 600 label above a 52 px surface
  field with radius 12, hairline border and optional prefix glyph or trailing
  widget. A focused field draws a device-coloured dot spot below it and a
  device ring; an error field uses the danger colour. A note sits below in
  muted ink, or the danger colour in error.
- `TonePasswordStrength` (`tone_password_strength.dart`) goes under every field
  that sets a new password: three 4 px bars (rose, amber, green) and one line of
  text. It advises and never blocks; the form keeps its own length rule.
- Toggles, checkboxes, chips, segmented controls, select fields, step dots and
  code inputs are separate widgets in `tone_toggle.dart`, `tone_toggle_row.dart`,
  `tone_checkbox.dart`, `tone_choice_chip.dart`, `tone_segmented.dart`,
  `tone_select_field.dart`, `tone_steps.dart` and `tone_code_input.dart`.
- `ToneFolderTabs` and `ToneFolderSwipe` (`tone_folder_tabs.dart`) are Columns
  where three columns do not fit: the folders beside the open one as 44 px tabs
  over a full-width list, with a 2 px device-coloured marker. A sideways swipe
  over the list does the same, and the next folder comes in from that side over
  240 ms. A folder with nothing beside it shows no tabs.
- `TonePushedHeader` (`tone_pushed_header.dart`): a 28 / 700 title, one
  optional muted line and optional trailing actions. On phones the
  right-aligned back arrow sits on its own row above the title. On desktop
  (width ≥ 760) the back arrow and trailing action sit at the title's right
  edge; `wideBackAbove` moves the back arrow above the title and
  `wideEdgeOutset` shifts the actions past the content column, as far as the
  window has room (`toneEdgeOutset`).
  `TonePushedActionHeader`
  (`features/dashboard/presentation/tone_pushed_action_header.dart`) adds a
  trailing action and drops it below the title when the width is too tight.
  Tab-root screens use the large 32 / 700 title with the ⋯ menu where the
  board draws one.

### P1 progress

File: `frontend/lib/src/core/widgets/tone/tone_progress.dart`.

- `ToneProgressBar` is a 4 px determinate bar (6 px in hero cards) in the role
  accent on a `track` or `mono.tab` track. Its leading edge dissolves into a
  staggered dot lattice.
- `indeterminate: true` sweeps a short run across the track. It honours reduced
  motion by drawing a static run.
- `ToneLoader` is the rotating `loader-circle` glyph used in busy buttons,
  rows and job actions. Material `CircularProgressIndicator` is not used.
- `ToneSkeleton` (`tone_skeleton.dart`) draws raised placeholder rows with a
  static card shape and optional semantics label.

### G1 glow

Files: `tone_glow_card.dart` and `halftone_painter.dart`.

`ToneGlowCard` is a hairline card on the tone surface with a role-coloured
halftone dot glow. The glow is a radial dot field (`HalftoneKind.radialGlow`)
at 0.42 opacity in dark and 0.32 in light, clipped to the card's 16 px radius.
The glow sits on the art side of a status card (default alignment
`Alignment(0.5, 0)`, radius 150). `HalftonePainter` implements every dot treatment:
`radialGlow` (G1), `iconSpot` (I3), `buttonHalo` (B7e), `tabFloor` (T6),
`railMarker` (RL1), `edgeFade` (banner) and `tileHighlight` (R1).

### Illustrations

File: `frontend/lib/src/core/widgets/tone/tone_illustration.dart`; assets in
`frontend/assets/illustrations/`.

There are 17 H3 halftone subjects: `protected`, `first`, `restore`, `offline`,
`sync`, `error`, `conflict`, `files`, `search`, `share`, `signin`, `recovery`,
`locked`, `done`, `devices`, `connect` and `paused`. Each ships as
`<subject>-dark.svg` and `<subject>-light.svg`. `ToneIllustration` picks the
asset from the theme brightness and draws it at a 4:3 box
(`height = 0.75 × width`). Illustrations are decorative by default
(`excludeFromSemantics`).

### Banners

File: `frontend/lib/src/core/widgets/tone/tone_banner.dart`.

`ToneBanner` is an inline status card: a tinted hairline card with a role
tint, a halftone edge fade on the left, an I3 icon, a 14 / 600 title, an
optional 12.5 body and an optional compact secondary action. It never blocks
and is not dismissed by the user; it disappears when the condition clears. If
the action does not fit, it stacks below the text. Related notice text uses
`ToneErrorNote`, `ToneHint`, `ToneBody` and `ToneNote` in `tone_text.dart`.

### Toasts with the 5-second undo

File: `frontend/lib/src/core/widgets/tone/tone_toast.dart`.

- `ToneToast` is a floating blurred surface (tab fill, hairline, 30 px blur,
  floating shadow, radius 18) with an R1 role tile, a title, an optional second
  line, an optional action label and an optional 2 px rose countdown bar along
  the bottom.
- Types: `success` (green, `circle-check`), `info` (device, `info`), `warning`
  (amber, `triangle-alert`) and `error` (rose, `circle-alert`). A caller may
  pass another role or icon for one toast (for example sign-out uses
  `log-out`).
- `showToneToast` shows a transient toast: 4 s for success and info, 5 s for
  warning, 6 s for error.
- `showUndoToast` is the A3 pattern. The caller applies the change at once,
  then the toast shows `Undo` for 5 s by default. Expiry or replacement calls
  `onCommit`; tapping Undo calls `onUndo` and closes the toast. A toast that
  leaves the tree commits, so a confirmed action is never dropped.
- Only the newest toast shows. A newer toast commits any pending undo toast
  before it replaces it.
- Placement: on phones, 24 px above the safe bottom outside the shell; inside
  the shell it sits above the tab bar, or above the pill when the pill is
  visible. On desktop (width ≥ 760) it sits bottom-right above the pill, or
  100 px above the bottom (its top edge at height − 100). The keyboard lifts
  it on phones.
- `ToneToastScope` is mounted by the shell (`three_tab_shell.dart`) and feeds
  the pill and tab-bar state to the overlay.

### Sheets and side panels

File: `frontend/lib/src/core/widgets/tone/tone_sheet.dart`.

- `showToneSheet` opens a modal bottom sheet below 760 px: radius 28 on the
  top corners, a grabber, a sheet surface, the theme scrim (`mono.scrim`), an
  optional title and subtitle and an optional `Close` link. At 760 px and
  wider it opens a 440 px panel on the window's right edge with an X close
  button (key `toneSidePanelKey`).
- Sheets collect input or review a choice before data changes. A plain
  confirmation is an undo toast instead.
- `showReviewSheet` takes `ToneReviewRow` rows, a commit button and a quiet
  cancel (`Not now` by default), and resolves true only on commit.
- Screens that sit beside the desktop rail use `ToneSidebarSection` in
  `tone_sidebar.dart` and the desktop sidebar widgets
  (`DesktopSidebarColumn`, `SidebarActivitySection`, and others) in
  `frontend/lib/src/features/activity/presentation/desktop_sidebar.dart`.

### Activity pill, job list and jobs

Files: `frontend/lib/src/features/activity/presentation/activity_widgets.dart`,
`frontend/lib/src/features/activity/application/activity_jobs.dart`,
`frontend/lib/src/features/activity/application/inline_jobs.dart`,
`frontend/lib/src/features/activity/application/job_results.dart`,
`frontend/lib/src/features/activity/application/activity_history.dart`,
`frontend/lib/src/features/dashboard/presentation/activity_screen.dart`.

- **N1 pill** (`ActivityPill`): a 58 px floating pill with a 34 px role tile,
  the job title, the percentage or `· Paused`, a `+N` count when more jobs are
  listed, a 4 px progress bar and a `chevron-up` glyph. It sits above the
  phone tab bar (10 px clear) or at the bottom-right of desktop content.
  Tapping opens the N1+ list.
- **N1+ list** (`ActivityListPanel`): a floating list (no scrim) with the
  title `Activity`, a `Pause all` action when any job can pause, one row per
  job with a role tile, title, subtitle or `Paused` in amber, progress bar and
  the buttons the job supports, plus an `Open Activity` footer. Escape and a
  tap outside close it.
- **N2 inline progress**: the screen that started a job shows progress inline.
  `InlineJobRegistration` hides those job ids from the pill while that screen is
  visible (`InlineActivityJobIds`). The pill appears after the user leaves.
- **N3 Activity screen** (`ActivityScreen`): header `Activity` with the
  subtitle `<backup> · backups, sync and recovery` (or plain `Backups, sync
  and recovery` with no backup), a ⋯ menu with `Refresh` and `Clear history`,
  and a back arrow when the route can pop. Running and queued jobs sit above
  history; the phone hero card uses a role-based H3 illustration (`restore`,
  `sync`, `protected`, `done`, `error`, or `paused` when paused) and shows the
  job's actions (`Resume` or `Pause`, and `Cancel` where supported). Failed
  jobs lead with a rose card and `Retry`. Empty, loading and error states use
  `ToneEmptyState` and `ToneSkeleton`.
- **Pause, Resume and Cancel**:
  - Backups, restores, archive downloads and selection downloads can pause.
    Exports and unlock show Cancel only. A paused row shows `Paused` in amber
    and a `Resume` (play) button; a running pausable row shows `Pause`
    (pause).
  - Folder sync and maintenance jobs never pause; they show `Cancel` where the
    runner allows it.
  - `Pause all` pauses every pausable running job and hides when none can
    pause.
  - `Cancel` stops the job gracefully and drops it; it does not resume. Data
    already uploaded is still reused by the next backup.
  - A paused backup, restore or download resumes automatically on the next app
    launch, or earlier when the user taps `Resume`.
- **New activity jobs** include `Creating backup location` and `Syncing
  settings` (result reads like `2 changes · 1 conflict to review`). Connecting
  to a provider stays in-screen and is not an activity job.
- **Job results** (`job_results.dart`): when a background job finishes
  (repair, format upgrade, copy and similar), `JobResults.report` shows a toast
  over whatever screen is open, and posts an OS notification when the app is in
  the background. The notification text matches the toast.
- **Clear history**: the Activity ⋯ item `Clear history` shows the 5-second
  undo toast `History cleared` with `Undo`. Expiry stores a per-backup cutoff
  in app preferences (`activity_history_cleared_at::<id>`); entries older than
  the cutoff are hidden on this device. Undo restores the previous cutoff.
  Versions are never deleted and stay in Version history.
- **Sign out**: `startPendingSignOut` in
  `frontend/lib/src/features/settings/application/pending_sign_out_provider.dart`
  uses the same A3 undo toast (`Signed out`, `log-out` icon, 5 s). `logout()`
  runs when it commits; Undo keeps the session.

### Desktop layout

Files: `frontend/lib/src/core/widgets/three_tab_shell.dart` (shell and rail),
`frontend/lib/src/core/widgets/desktop_title_bar.dart` (title bar),
`frontend/lib/src/core/widgets/quiet_ui.dart` (`QuietPage`).

- Below 760 px the shell uses the floating T6 tab bar: 64 px high, radius 32,
  blur 30 px, hairline, floating shadow, three icon + label tabs (`Files`,
  `Backup`, `Settings`). The active tab gets an I3 dot spot under its icon and
  a T6 halftone floor. Labels clamp at 1.3× text and stay in semantics.
- At 760 px and wider the shell uses the 72 px RL1 icon rail on the left: a
  hairline right edge, three 40 px icon buttons with tooltips, an I3 dot spot
  and a sideways RL1 dot field beside the active icon. The tab content gets
  72 px left padding. The rail draws no logo; the title bar owns the wordmark.
  On a phone on its side the rail also clears the camera.
- Desktop title bar: 45 px high (constant `kDesktopTitleBarHeight`), canvas
  fill, one bottom hairline, the Syncter mark and tracked wordmark, the
  `⌘P` / `Ctrl+P` palette hint, drag-to-move, double-tap maximize, macOS
  traffic-light dots on the left or Windows/Linux buttons on the right.
- Desktop content columns start 48 px inside the body (`QuietPage`), which is
  window x = 120 beside the 72 px rail. Wide screens use a 400 px right
  sidebar for related activity or context.
- The desktop breakpoint is 760 px, shared by the shell, `QuietPage`,
  `TonePushedHeader` wide layout, sheets (`toneSheetBreakpoint`) and toast
  placement. `ActivityScreen` switches to its two-column layout at 900 px.
- The 400 px sidebar and the two-column gate start at 1100 px
  (`toneTwoColumnBreakpoint`). Between 760 and 1100 px, which is most tablets,
  an unfolded phone and a phone on its side, a page has the rail and one column.
- A window can change size at any time: a phone folds, a tablet turns, a split
  moves. Typed text, focus, the scroll position and the open folder must stay.
  `frontend/test/site_media_capture_test.dart` checks this, and that every main
  screen fits these sizes.
- The command palette (Ctrl/Cmd+P) is a route above the navigator
  (`frontend/lib/src/core/widgets/command_palette.dart`, opened by
  `_CommandPaletteHost` in `frontend/lib/src/app.dart`). Shortcuts: `+P` palette,
  `+N` Back up, `+R` refresh, `+,` settings; macOS uses `meta`, other
  platforms `control`. Shortcuts stay dormant while the vault gate blocks the
  app.

### App icon and launch screens

Assets: `frontend/assets/brand/syncter-logo.svg`.

- **Icon art**: the picked M1h "Refined stage" — the clean round Syncter mark
  over a blue-to-violet dot pool (`#7DB2FF` to `#7C3AED`) on the black stage.
  The mark shape is the same round mark the app draws.
  Every size is rasterised from one 1024 px master through the design
  renderer and ImageMagick.
- **Platform icons**: iOS `AppIcon.appiconset` (including dark and tinted
  1024 px variants), macOS `AppIcon.appiconset`, Android adaptive icon layers
  (`ic_launcher_background`, `ic_launcher_foreground`,
  `ic_launcher_monochrome`), web `icons/Icon-192.png`, `Icon-512.png`,
  `Icon-maskable-192.png`, `Icon-maskable-512.png`, `apple-touch-icon.png` and
  `favicon.svg` / `favicon.png`. Android notification small icons are
  `drawable-*/ic_stat_syncter.png`.
- **Launch screens**:
  - iOS: `LaunchScreen.storyboard` with `LaunchImage` dark and light assets
    and `LaunchBackground` colour (white / black).
  - Android: `launch_background.xml` shows `launch_mark` on the
    `launch_canvas` colour (`#FFFFFF` light, `#000000` dark); Android 12+
    (`values-v31`, `values-night-v31`) uses `windowSplashScreenBackground` and
    `windowSplashScreenAnimatedIcon` = `splash_icon`; navigation bars use the
    canvas colour in both modes.
  - macOS: `MainFlutterWindow` paints the window background black or white for
    the system appearance before Flutter's first frame.
  - Web: `frontend/web/index.html` defines a first-frame loader in Screen tone
    colours; `frontend/web/flutter_bootstrap.js` removes it when the engine
    reports the first frame. `manifest.json` uses black background/theme
    colours; browser chrome follows `prefers-color-scheme` (`theme_color`
    black on dark, white on light).
- Status and navigation bars follow the theme brightness: transparent status
  bar with contrasting icons, and a navigation bar in the canvas colour
  (`#000000` / `#FFFFFF`) through `_systemUiOverlayStyle` in
  `frontend/lib/src/app.dart`.

### Motion

File: `frontend/lib/src/core/theme/app_tokens.dart` (`AppMotion`,
`AppShadows`) and `frontend/lib/src/core/widgets/tone/`.

- Tokens: `fast` 90 ms, `standard` 160 ms, `slow` 240 ms, one curve
  `Curves.easeOutCubic`.
- Buttons and toggles animate their fill for 160 ms, and the segmented control's
  marker slides to the new choice in the same time. Progress bars animate
  values over 400 ms; indeterminate bars sweep over 1400 ms; `ToneLoader`
  rotates in 900 ms. Toasts time out over their lifetime and animate the undo
  countdown bar.
- The command palette fades over 120 ms.
- Reduced motion: `MediaQuery.disableAnimationsOf` skips palette fade, stops
  progress sweep and draws a static run, and removes surface hover animation.
- Do not animate layout on first paint.

#### Motion system

- **Feel: calm.** Smooth ease-out, no bounce or overshoot anywhere. Larger
  moves take 240–280 ms; small state changes 160 ms; tints 90 ms.
  `AppMotion.page` is 280 ms; keep `Curves.easeOutCubic` as the one curve.
  Exits run at about three quarters of the enter time.
- **Pushed pages: slide with depth.** The new page slides in from the
  trailing edge over the old one; the old page drifts back about 30% and dims.
  The back swipe follows the finger on iOS and Android; desktop and web keep
  keyboard and button back. 280 ms.
- **Card to detail: container transform.** When a backup, sync pair or file
  card opens its detail, the card grows into the page and the page content
  fades in over it; closing shrinks it back into the card. 280 ms.
- **Tab switches:** the content cross-fades (160 ms). The T6 dotted floor
  under the active tab, and the RL1 rail marker on desktop, glide to the new
  tab with the same calm curve (240 ms, no spring). No other halftone dots
  animate: G1 glows stay still, and success has no ripple.
- **Sheets and side panels:** slide in from the bottom (phone) or the
  trailing edge (desktop) over 240 ms while the scrim fades in over 160 ms;
  dismissal reverses faster.
- **Lists:** rows arrive together with one short fade; no stagger.
- **Buttons:** on press, a slight scale (to about 0.97) and fill change over
  90 ms, released over 160 ms. Toggles slide their thumb over 160 ms.
- **Toasts and the N1 pill:** slide up and fade in over 240 ms, fade out over
  160 ms. The pill grows into the N1+ list with a size and fade change.
- **Reduced motion:** every move becomes a plain fade, or no animation where
  a fade adds nothing. The back swipe still works. The hold button keeps its
  fill and its full 1500 ms: they are the confirmation, not decoration.

### Accessibility

- WCAG 2.2 AA is the baseline. Ink steps and the danger colour are chosen for
  contrast in both themes (`#C55454` dark / `#B94545` light for errors).
- Touch targets: invisible hit areas are at least 44 px through
  `ToneTapTarget` (`tone_tap_target.dart`). The drawn control keeps its board
  size; the extra hit area may be capped on sides so it never covers a
  neighbour. `ToneLink`, `ToneIconButton`, `ToneCheckbox`, `ToneChoiceChip`,
  `ToneSegmented` and toast actions use it. Activity job actions use a 44 px
  high slot whose hit width is capped at the gap to the next action. Primary
  and secondary `ToneButton` controls are 50 px high (40 px compact).
- Focus: a 2 px `AppFocusRing` (`surface_card.dart`) and 45% focus overlay
  appear on keyboard focus. Buttons respond to Enter and Space. The rail and
  tab bar announce their labels and selected state.
- Semantics: headings, buttons, progress values (`ToneProgressBar` announces
  a percentage or accepts a label), live regions on toasts, error lines and
  busy rows. Illustrations are excluded unless a screen needs the label.
- Text scaling: layouts support 1.3× text at 320 px without cut-off labels.
  Side-by-side buttons stack vertically; banners stack the action.
- A gesture always has another way: the version strip has arrows on phones and
  increase/decrease actions for a screen reader, the tabs do what a swipe over
  the list does, and a screen reader's tap on a hold button confirms, after it
  read the action's name.
- Status is never carried by colour alone: text labels accompany role colours
  (`Paused`, toast copy, progress labels).

---

## File map

| Concern | File |
|---|---|
| Tokens, palette, roles, type, Material themes | `frontend/lib/src/core/theme/app_theme.dart` |
| Edge, motion, shadow, text aliases | `frontend/lib/src/core/theme/app_tokens.dart` |
| Theme mode storage and controller | `frontend/lib/src/core/theme/appearance_settings.dart` |
| Role, radius, spacing, type and effects tokens | `frontend/lib/src/core/widgets/tone/tone_tokens.dart` |
| Halftone dots (G1, I3, B7e, T6, RL1, banner, R1) | `frontend/lib/src/core/widgets/tone/halftone_painter.dart` |
| B7e button and button pair | `frontend/lib/src/core/widgets/tone/tone_button.dart`, `tone_button_pair.dart` |
| Hold to confirm (A1) | `frontend/lib/src/core/widgets/tone/tone_hold_button.dart` |
| Folder tabs and swipe | `frontend/lib/src/core/widgets/tone/tone_folder_tabs.dart` |
| New-password strength | `frontend/lib/src/core/widgets/tone/tone_password_strength.dart` |
| I3 icon, R1 tile, badge | `frontend/lib/src/core/widgets/tone/tone_icon.dart` |
| P1 progress, loader, progress painter | `frontend/lib/src/core/widgets/tone/tone_progress.dart` |
| G1 status card | `frontend/lib/src/core/widgets/tone/tone_glow_card.dart` |
| H3 illustrations | `frontend/lib/src/core/widgets/tone/tone_illustration.dart`, `frontend/assets/illustrations/` |
| Banner and empty state | `frontend/lib/src/core/widgets/tone/tone_banner.dart` |
| Toasts and 5-second undo | `frontend/lib/src/core/widgets/tone/tone_toast.dart` |
| Sheet and side panel | `frontend/lib/src/core/widgets/tone/tone_sheet.dart` |
| Rows, cards, headers, links, fields, inputs | `frontend/lib/src/core/widgets/tone/tone_row.dart`, `tone_card.dart`, `tone_section_header.dart`, `tone_pushed_header.dart`, `tone_link.dart`, `tone_field.dart`, `tone_text.dart`, `frontend/lib/src/features/dashboard/presentation/tone_pushed_action_header.dart` |
| Toggles, checkboxes, chips, segmented controls, select fields, steps, code inputs | `frontend/lib/src/core/widgets/tone/tone_toggle.dart`, `tone_toggle_row.dart`, `tone_checkbox.dart`, `tone_choice_chip.dart`, `tone_segmented.dart`, `tone_select_field.dart`, `tone_steps.dart`, `tone_code_input.dart` |
| Skeletons | `frontend/lib/src/core/widgets/tone/tone_skeleton.dart` |
| Touch target | `frontend/lib/src/core/widgets/tone/tone_tap_target.dart` |
| Shell, T6 tab bar, RL1 rail, activity layer | `frontend/lib/src/core/widgets/three_tab_shell.dart` |
| Desktop title bar | `frontend/lib/src/core/widgets/desktop_title_bar.dart` |
| Quiet page scaffold and shared primitives | `frontend/lib/src/core/widgets/quiet_ui.dart` |
| Focus ring and interactive cards | `frontend/lib/src/core/widgets/surface_card.dart` |
| Command palette | `frontend/lib/src/core/widgets/command_palette.dart` |
| Activity pill, list, job rows | `frontend/lib/src/features/activity/presentation/activity_widgets.dart` |
| Activity jobs source and pause/cancel actions | `frontend/lib/src/features/activity/application/activity_jobs.dart` |
| Inline-job visibility (N2) | `frontend/lib/src/features/activity/application/inline_jobs.dart` |
| Job results toast and OS notification | `frontend/lib/src/features/activity/application/job_results.dart` |
| Clear history cutoffs and undo | `frontend/lib/src/features/activity/application/activity_history.dart` |
| Activity screen (N3) | `frontend/lib/src/features/dashboard/presentation/activity_screen.dart` |
| Sign-out undo window | `frontend/lib/src/features/settings/application/pending_sign_out_provider.dart` |
| Icon assets and sources | `frontend/assets/icons/README.md` |
| Design preview harness | `frontend/tool/design_preview/main.dart` |
