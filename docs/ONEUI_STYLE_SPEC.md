# One UI style (Settings > Appearance > Style)

A third visual style modelled on Samsung One UI 6–7 (Samsung Music, My Files,
Settings). Selectable next to Apple Music and Material; the default stays
Apple Music. Imitate the look only: no Samsung fonts (SamsungOne / Sharp
Sans), icons or other Samsung assets are bundled. Use the system sans font.

It shares the app's single layout (see APPLE_STYLE_SPEC.md: shell, large
titles, Now Playing order, detail headers, grouped settings) and differs in
visuals, like Material does.

## Plumbing

- `AppStyle { material, apple, oneUi }` in
  `lib/state/appearance_providers.dart`; pref name `oneUi`. Unknown values
  still fall back to apple.
- `OneUiTokens` ThemeExtension in `lib/ui/theme/oneui_style.dart`, present
  only on One UI themes, with `context.isOneUi` and `context.oneUi`.
  `context.isApple` stays false for One UI, so every existing Material/shared
  branch keeps working; One UI-specific visuals branch on `context.isOneUi`.
- `context.layoutTokens` for One UI returns `OneUiTokens.layout` (an
  `AppleTokens` filled with the One UI palette below), so shared layouts get
  One UI colours with no code change.
- `AppTheme.buildOneUi(Brightness)` in app_theme.dart builds the ThemeData.
  app.dart picks it for theme/darkTheme when the style is oneUi (no dynamic
  colour; One UI uses its own blue). Pure black applies (One UI dark is black).
- Settings > Appearance > Style: Apple Music / Material / One UI.

## Palette

| role | light | dark |
|---|---|---|
| accent (text, icons) | #0063D3 | #4A9AFF |
| accentFill (filled buttons, chips, switch track) | #0063D3 | #1F6FE5 |
| onAccent | #FFFFFF | #FFFFFF |
| background (behind cards) | #F6F6F6 | #000000 |
| card / grouped cell | #FFFFFF | #171717 |
| elevated (sheets, dialogs) | #FFFFFF | #252525 |
| label | #010101 | #FAFAFA |
| secondaryLabel | #666666 | #A5A5A5 |
| tertiaryLabel (hints only, ≥3:1) | #858585 | #6F6F6F |
| separator | #E3E3E3 | #2E2E2E |
| fill (chips, search field) | #EBEBEB | #2A2A2A |
| switch track on | accent | accent |
| error | #D32F2F | #FF5A50 |

All text/background pairs must meet WCAG AA (4.5:1 body, 3:1 large/icons).
Check with the existing test/ui/light_mode_contrast_test.dart approach.

## Shape and type

- Corner radius 26 for cards and list groups, 22 for album/playlist art in
  grids, 12 for covers in rows, 28 for sheets (top) and dialogs, full pill
  for buttons and chips.
- Type: system sans. Big title 32 w700 (expanded header); app bar title 20
  w700; section header 14 w700 in accent colour; list title 17 w500; subtitle
  14 w400 secondaryLabel; buttons 15 w700.
- Ripple: Material ink sparkle off; use InkRipple with a soft highlight
  (One UI keeps a ripple, unlike iOS).
- Page transitions: Material fade-through-like (ZoomPageTransitionsBuilder).

## Signature One UI elements

1. **Viewing area header (reachability).** Each top-level tab and detail
   screen opens with a tall header: the large title (32 w700) and an optional
   subtitle (e.g. "120 songs") sit centred in roughly the top 30–38% of the
   screen height. Scrolling collapses it smoothly into a normal 56 px app bar
   with the title at 20 w700 left aligned; actions (search, more) stay on the
   collapsed bar's right. Implement as a SliverAppBar-style sliver (expanded
   height = 0.35 × screen height, min 56 + top inset), used where the shared
   layout currently shows the large title. In landscape or very short screens
   use the normal large title instead.
2. **Content in rounded cards on a grey background.** List content (songs,
   settings groups, library menu rows) sits in white (dark: #171717) cards,
   radius 26, 12 px side margin, 12 px between cards; rows inside are
   separated by inset hairlines. Grids sit directly on the background.
3. **Bottom navigation.** A flat bar the full width, background = background
   colour, no pill indicator: the selected tab shows its icon and label in
   label colour w700 with a small accent dot/underline; unselected ones are
   secondaryLabel. Height 64 + bottom inset. Keep the app's own tabs.
4. **Mini player.** A rounded card (radius 26, card colour, soft shadow in
   light, none in dark) floating above the nav bar with 12 px margins: 48
   cover radius 12, title 16 w600 + artist 13 secondary, play/pause and next
   as plain accent icons, a thin 2 px accent progress line along the bottom
   inside the card. Swipe gestures are unchanged (shared TrackSwipe).
5. **Now Playing.** Same layout as the other styles. Background: the artwork
   colour softened (existing gradient background, lighter blur), foreground
   white. Play/pause in a filled circle (64, white with dark glyph), previous
   / next as plain glyphs. Scrubber: 4 px track, accent-free white fill with a
   small round thumb. Favourite is a heart.
6. **Dialogs appear at the bottom** (One UI puts pop-ups near the thumb):
   bottom-anchored card with 28 radius and 12 px margins, title 20 w700,
   actions as full-width-split text buttons in accent. Use the dialog theme
   plus `alignment: Alignment.bottomCenter` (insetPadding 12).
7. **Sheets:** radius 28 top, grabber 36×4, background elevated colour.
8. **Switches:** One UI style: track accent when on, grey #CFCFCF / #3A3A3A
   when off, white thumb with no icon, no outline.
9. **Buttons:** filled = accent pill; tonal = fill colour pill with label
   colour text; text buttons accent w700.
10. **Search field:** pill (radius 999), fill colour, 44 high, magnifier icon.

## Out of scope

No Samsung fonts or icons, no Edge panels, no blur glass (One UI uses solid
surfaces; EffectsLevel only affects the Now Playing background here).
