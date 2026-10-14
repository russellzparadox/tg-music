---
name: TG Music
description: Material 3 Expressive music player for Telegram audio; calm dense lists, one loud player.
colors:
  seed-fallback: "#6750A4"
  primary: "dynamic: ColorScheme.primary (observed teal #80D4D4 dark)"
  on-primary: "dynamic: ColorScheme.onPrimary"
  primary-container: "dynamic: ColorScheme.primaryContainer"
  secondary-container: "dynamic: ColorScheme.secondaryContainer"
  surface: "dynamic: ColorScheme.surface"
  surface-container-low: "dynamic: ColorScheme.surfaceContainerLow"
  surface-container-high: "dynamic: ColorScheme.surfaceContainerHigh"
  on-surface-variant: "dynamic: ColorScheme.onSurfaceVariant"
  error: "dynamic: ColorScheme.error"
  error-container: "dynamic: ColorScheme.errorContainer"
typography:
  display-small:
    fontFamily: "Roboto (system)"
    fontSize: "36sp"
    fontWeight: 800
    lineHeight: "44sp"
    letterSpacing: "-0.5"
  headline-medium:
    fontFamily: "Roboto (system)"
    fontSize: "28sp"
    fontWeight: 700
    lineHeight: "36sp"
  title-medium:
    fontFamily: "Roboto (system)"
    fontSize: "16sp"
    fontWeight: 700
    lineHeight: "24sp"
  body-medium:
    fontFamily: "Roboto (system)"
    fontSize: "14sp"
    fontWeight: 400
    lineHeight: "20sp"
  label-medium:
    fontFamily: "Roboto (system)"
    fontSize: "12sp"
    fontWeight: 600
    lineHeight: "16sp"
    fontFeature: "tnum"
rounded:
  xs: "4dp"
  s: "8dp"
  m: "12dp"
  l: "16dp"
  lg: "20dp"
  xl: "28dp"
  xxl: "48dp"
  full: "999dp"
spacing:
  xs: "4dp"
  s: "8dp"
  m: "12dp"
  l: "16dp"
  xl: "24dp"
  xxl: "32dp"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    rounded: "{rounded.full}"
    height: "56dp"
  track-row:
    backgroundColor: "transparent"
    rounded: "{rounded.lg}"
    height: "72dp"
  track-row-current:
    backgroundColor: "{colors.secondary-container}"
  mini-player:
    backgroundColor: "{colors.primary-container}"
    rounded: "{rounded.xl}"
  play-button:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    size: "88dp"
  selection-bar:
    backgroundColor: "{colors.secondary-container}"
    height: "64dp"
---

# Design System: TG Music

## Overview

**Creative North Star: "The Quiet Library, the Loud Player"**

The library is a calm, dense, scannable tool: a large collection the user searches and filters with one hand. The player is the one expressive stage: big cookie-shaped cover, a wavy seek bar that moves when music plays, a play button that morphs between circle and cookie. Expression is spent on the player and on primary actions; lists stay flat, aligned and fast. Dynamic Color from the wallpaper does the personality work, so the palette is never hand-picked in screens.

This is an Operate-mode product (see PRODUCT.md): familiarity and scanability outrank decoration. Material 3 governs structure, navigation and interaction; Expressive supplies shape, spring motion, and emphasized type weight.

**Key Characteristics:**
- Dynamic Color roles only; no raw hex in screens. Dark theme is first-class.
- Pill (stadium) buttons, 20 dp row shapes, 28 dp containers, cookie polygons for identity.
- One authored moment per screen: the player's morph/wave. Everything else is state feedback.
- Springs (ExpressiveMotion) for movement, no-overshoot springs for color/opacity; instant or cross-fade when the system asks to remove animations.
- Roboto system face, weight and size carry hierarchy (w700 to w800 on titles).

## Colors

Strategy: Restrained. The scheme is whatever the wallpaper yields; the fallback is a vibrant scheme seeded from #6750A4.

### Primary
- **Dynamic Primary** (observed teal on device): play button fill, selected controls, artist line on Now Playing, active seek segment, focus ring. At most one primary-filled element per screen region (play button, FAB, or Continue button).

### Secondary
- **Secondary Container**: the current track row, transport prev/next, selected nav indicator, tonal buttons.

### Neutral
- **Surface / SurfaceContainerLow / High**: page, grouped Settings tiles, inputs and search.
- **PrimaryContainer**: mini player and the Now Playing gradient wash (alpha 0.55 to surface).
- **OnSurfaceVariant**: secondary text, durations, helper text.
- **Error / ErrorContainer**: failures, favorites-on heart container, destructive actions.
- **Pure black (opt-in, dark mode only)**: Settings > Pure black theme swaps the surface roles for black (`surface`, `surfaceDim`, `surfaceContainerLowest`) and near-black steps (`surfaceContainerLow` #0B0B0B, `surfaceContainer` #111111, `surfaceContainerHigh` #191919, `surfaceContainerHighest` #222222). Accent roles are unchanged. It is built in `AppTheme.toBlack`, which is the only place with literal colors outside the default theme.

### Named Rules
**The Roles-Only Rule.** Screens reference `Theme.of(context).colorScheme.<role>`; a literal `Color(0x...)` or `Colors.x` (except `Colors.transparent`) is a defect. The theme builders (`AppTheme`, including `toBlack`) are the only exception.
**The One Voice Rule.** Primary fill appears on one dominant element per region. Inactive states never use a saturated fill.
**The Tinted Secondary Rule.** Secondary text on a colored container uses that container's `on*` role, not an alpha-gray (alpha on the `on*` role is allowed down to 0.75).

## Typography

**Font:** Roboto (system) for everything. No display face.

**Character:** Confident and heavy. Expressive emphasis comes from w700/w800 and negative tracking on large text, not from a second family.

### Hierarchy
- **Display Small** (w800, 36sp): not used in app bars; reserved for onboarding and login titles when the keyboard is closed. Prefer Headline Large on login.
- **Headline Large/Medium** (w800/w700, 32/28sp): tab titles on Home, Now Playing track title.
- **Title Medium** (w700, 16sp): list row titles, group titles, dialog titles.
- **Body Medium** (w400, 14sp): row subtitles, descriptions, messages. Max measure 65 to 75ch for prose.
- **Label Medium/Large** (w600/w700, 12/14sp): chips, durations, status lines. Durations and counters use tabular figures (`FontFeature.tabularFigures()`).

### Named Rules
**The Role Rule.** Never set `fontSize` by hand in a screen; pick a `textTheme` role. (Only the flag emoji in the country picker is exempt.)
**The Scale Rule.** All text is sp and must survive font scale 1.3 without clipping essential labels; rows ellipsize, controls wrap.

## Layout

- Horizontal gutter 16 dp on lists and 24 dp on forms; Now Playing 24 dp.
- Vertical rhythm on a 4 dp base: 4 / 8 / 12 / 16 / 24 / 32. Tight inside a group (4 to 8), generous between groups (16 to 24).
- Compact width: bottom NavigationBar (5 destinations: Home, Songs, Artists, Albums, Playlists) plus mini player above it. Width >= 600 dp: NavigationRail on the start edge, mini player pinned at the bottom of the content pane. Chats is not a tab; it is a row in Settings.
- Search lives only where it works (Songs). Screen titles are Headline Medium; the tab title is not repeated by a second header.
- Home is a vertical stack of carousel sections (quick picks, recently played, most played, forgotten favorites, recently added), each with a title row and an optional text button (History, Stats). Empty sections are left out, never shown as empty boxes.
- The sort and filter bar sits in one 48 dp row above the Songs list. Group detail keeps only a sort button in the app bar.
- Lists are flat rows (no card per row). Grouped, connected containers (`groupedRadius`) are for Settings and short sets of related actions.
- Edge-to-edge with system insets, predictive back enabled.

## Elevation & Depth

Tonal layering, not shadows. Depth is surface-container steps: surface to SurfaceContainerLow to High. The mini player and Now Playing wash use PrimaryContainer. No custom drop shadows, no glass; the one exception is the opt-in Blur player background (see Player background below). Modal sheets use the theme's 32 dp top radius with a drag handle.

### Named Rules
**The Tonal Depth Rule.** If a surface needs to stand out, move it one container step; never add an arbitrary `BoxShadow`.

## Shapes

- Buttons, search, nav indicator, chips on the toolbar: stadium.
- Row and input shape: 20 dp (`Corners.lg`). Cover thumbnails 16 dp. Cards and dialogs 28 dp. Sheets 32 dp top.
- Identity polygons from `material_new_shapes`: `cookie9Sided` cover on Now Playing, `softBurst` badge on login/splash, circle to cookie9Sided morph on the play button, `circle` cover in the mini player. Placeholders keep the same shape as the image.
- Transport group: prev and next are asymmetric 40/12 pills that visually connect to the round play button.
- Cover shape is a user setting (Cookie, Circle, Rounded square, Square, Flower, Arch) applied to every cover, not just Now Playing. The shapes above are the defaults; placeholders follow the chosen shape.

## Components

### Buttons
- **Shape:** stadium, min height 56 dp (filled/outlined), 48 dp touch floor everywhere.
- **Primary:** FilledButton, one per screen region. Destructive confirmation uses error colors.
- **Tonal / Outlined / Text:** secondary and tertiary actions in that order.
- **Loading:** an `ExpressiveLoader` of size 20 replaces the label (not `CircularProgressIndicator`).
- **Disabled:** theme default; never conveyed by color alone when the reason matters (say why in helper text).

### Play button (ExpressivePlayButton)
- 88 dp (Now Playing) / 48 dp (mini player). Circle when paused, cookie9Sided when playing, `AnimatedIcon(play_pause)` driven by the same controller. Squashes to 0.9 on press.
- **Loading:** the container becomes a morphing `ExpressiveLoader` at the same size with the play/pause glyph still drawn on top; the button never turns into an unlabeled blob.

### Track row
- Flat, 72 dp min height, 16 dp horizontal inset, cover 52 dp with 16 dp radius. Title one line (Title Medium), subtitle one line "Artist · Album" (album omitted when unknown or equal to the title).
- Current row: SecondaryContainer fill and a small equalizer glyph over the cover.
- Trailing: favorite dot (only when on), duration (tabular), download state (only the downloaded check and live progress; no "cloud" glyph), More button.
- Selection mode: the More button and status hide, except duration. The 52 dp cover gets a 24 dp check badge at its bottom-end corner (filled check in primary when selected, outlined circle when not), and the row fills with SecondaryContainer when selected. Each row exposes `Semantics(selected:)`.

### Mini player
- PrimaryContainer, 28 dp radius, 48 dp circle cover (Hero to Now Playing), title/artist, play button, next, 4 dp progress strip in `onPrimaryContainer`. Exposes one Semantics node "Now playing: title by artist, opens player".

### Selection bar
- 64 dp, SecondaryContainer. On Home it replaces the title row; in group detail it is the app bar. Left to right: close (tooltip "Cancel selection"), the count ("N selected", Title Medium, live region), Select all / Deselect all, Play, Add to playlist, and a More menu (Play next, Add to queue, Save to phone, Move to recycle bin, and Delete from Telegram chat when that setting is on).
- Back clears the selection before it leaves the screen. Selecting a different tab also clears it.

### Player background
- Default: the flat gradient from PrimaryContainer (alpha 0.55) to surface. This is the default and matches the rest of the app.
- Gradient: a vibrant scheme taken from the cover, so the wash follows each track.
- Blur: the cover, blurred and dimmed under a surface scrim (alpha 0.78) that fades to solid surface at the bottom. This is the one opt-in exception to the no-glass rule. Nothing else in the app blurs. The blur layer does not repaint on position ticks, and text must keep WCAG contrast (4.5:1 for body text) against the worst-case backdrop.

### Seek bar (WavySeekBar)
- 48 dp tall hit area, wave amplitude 4 dp animates only while playing and only when animations are enabled; 5 x 28 pill thumb. Semantics value "1:02 of 3:05" with increase/decrease (+/- 10 s).

### Inputs
- Filled, borderless, 20 dp radius, 2 dp primary border on focus, 2 dp error border on error. Helper text for hints (e.g. the 2FA password hint) sits under the field.

### Status and errors
- Transient feedback: floating Snackbar (action when useful). Persistent per-item problems: inline container (ErrorContainer, 16 dp radius, icon + sentence + Retry text button) in the place the user is looking; Now Playing shows it between track info and seek bar.
- Download/sync progress is a one-line label (Label Large, OnSurfaceVariant) with a 16 dp leading icon or loader, never a blocking dialog.

### Navigation
- Compact: NavigationBar, stadium indicator, labels always shown. Wide: NavigationRail with the same destinations. Settings is a plain IconButton in the Home title row.
- Now Playing's app bar holds the Playback tuning button (`Icons.tune_rounded`, 48 dp). It switches to a filled tonal style while any tuning value is not the default, so a changed speed or pitch is visible.

### Empty / loading
- Empty: 48 dp icon, Title Medium, one sentence, and the primary action to fill it ("Choose chats"). Loading lists: skeleton rows (SurfaceContainerHigh blocks), not a centered spinner.

## Do's and Don'ts

### Do
- Do theme everything through `ColorScheme` roles and `textTheme` roles.
- Do honor `MediaQuery.disableAnimationsOf(context)` in every looping or spring animation.
- Do give every icon-only control a tooltip and every custom gesture control a Semantics node.
- Do keep state visible: buffering, downloading, failed, synced.

### Don't
- Don't put a card around every list row, nest cards, or add colored side borders.
- Don't show a control that does not apply on the current screen (song search on the Artists tab).
- Don't repeat one action in two places on a screen (queue icon and "Up next" pill).
- Don't show a count whose size is noise (a 1,715 badge) as a primary label.
- Don't use hard-coded hex, gradient text, glass blur (except the opt-in Blur player background), or drop shadows.
- Don't use a display face, monospace as costume (monospace only for diagnostics and commands), or emoji as icons (flag emoji in the country picker is content).
