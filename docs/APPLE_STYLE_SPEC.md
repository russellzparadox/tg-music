# Apple Music style (Settings > Appearance > Style)

The app gets a second visual style modelled on Apple Music on iOS 26 and the
Apple Human Interface Guidelines. It is the default; the Material 3 Expressive
style stays selectable. Imitate the look only: no Apple fonts, SF Symbols or
other Apple assets are bundled.

Tokens: `lib/ui/theme/apple_style.dart` (`AppleTokens` ThemeExtension,
`context.isApple`, `context.apple`). Every Apple-only branch reads colours from
there; don't hard-code colours in screens. The Material style uses the same
layout and placement as this spec (shell, large titles, Now Playing order,
detail headers, grouped settings) and keeps Material 3 Expressive visuals:
shared layouts read `context.layoutTokens` (the Apple tokens, or the same
roles from the Material colour scheme) and branch on `context.isApple` only
for visuals (glass vs M3 surfaces, iOS vs M3 controls, ripples).

## Theme switch

- `appStyleProvider` (AppStyle.apple default / material) and
  `themeModeProvider` (system / light / dark) in
  `lib/state/appearance_providers.dart`.
- app.dart: `themeMode: ref.watch(themeModeProvider)`; Apple style uses
  `AppTheme.buildApple(Brightness)` for theme/darkTheme, Material uses the
  current dynamic-colour path. Pure black applies to Material dark only (Apple
  dark is already black).
- Settings > Appearance: "Style" (Apple Music / Material) and "Theme"
  (System / Light / Dark) as segmented choices at the top of the section.

## Global look (Apple theme)

- Type (HIG sizes, system sans): large title 34 bold (-0.4 tracking); title1
  28 bold; title2 22 bold; title3 20 semibold; headline 17 semibold; body 17;
  callout 16; subhead 15; footnote 13; caption 12/11. Map onto Flutter's
  TextTheme (headlineLarge=34 w700, headlineMedium=28, headlineSmall=22,
  titleLarge=20 w600, titleMedium=17 w600, titleSmall=15 w600, bodyLarge=17,
  bodyMedium=15, bodySmall=13, labelLarge=15 w600, labelMedium=13,
  labelSmall=11). Slight negative letter spacing on large sizes.
- Colours: accent #FA2D48 (dark #FC3C44) for tint: icons, selected tab,
  buttons, links, switches, progress, chevrons on "See All". Backgrounds pure
  white / pure black. Text label / secondaryLabel / tertiaryLabel.
- No Material ink ripple: use a subtle highlight (InkSparkle off, splash
  NoSplash, highlight = fill colour) so taps feel like iOS.
- Page transitions: Cupertino slide (`CupertinoPageTransitionsBuilder`) for
  every platform.
- Switches: Cupertino style (green #34C759 track when on, iOS default) via
  `Switch.adaptive`-like look; sliders thin with accent track.
- Dialogs: centered, 14 radius, title 17 semibold, actions as text buttons in
  accent; sheets: 12 radius top, grabber, elevated colour.
- Buttons: filled buttons are accent-filled rounded rectangles (radius 12);
  secondary "pill" buttons like Apple Music's Play / Shuffle under an album:
  fill colour background, accent icon + label, 12 radius, 50 high.

## App shell

- Navigation bar per screen: large title (34 bold, left aligned) in the
  scrolling content that collapses to a centered 17 semibold inline title in a
  translucent blurred bar after scrolling past it (SliverAppBar.large-like or a
  custom sliver). Bar actions are accent coloured icons.
- Tab bar: Apple Music iOS 26 has a floating, rounded, translucent tab bar
  (pill shape, blurred material, hairline border) with the mini player as a
  separate floating pill just above it. Tabs with icon above a 10 pt label,
  selected tint accent, others secondaryLabel. Keep the app's own tabs.
- Mini player: floating pill (radius 14-16) above the tab bar, blurred
  material, 48 cover (6 radius), title 15 medium single line (+ artist
  secondary 13), play/pause and next as plain glyph buttons (no circles),
  thin progress not shown (Apple has none). Tap opens Now Playing; swipe up
  too.
- Search field: rounded (10 radius) fill-coloured field with magnifier and
  placeholder "Search", 36 high.

## Lists

- Track row: 48-52 cover (6 radius), title 17 (single line), secondary 13-15
  line (artist), trailing ellipsis (`more_horiz`) in label colour; hairline
  separator inset to start at the text (not under the art); 56-64 row
  height. Currently playing row: title in accent with a small animated bars
  glyph.
- Library-style menu lists ("Playlists, Artists, Albums, Songs" style): rows
  with accent icon, 20 regular label, separators, chevron trailing.
- Section headers: 22 bold title with optional accent "See All" / chevron
  text button on the right.
- Grids/carousels (albums, chats, playlists): square art with 8-10 radius,
  title 13-15 medium under it, subtitle secondary 13; no card backgrounds.
- Settings and other forms: inset-grouped lists: grouped background, cells in
  groupedCell colour with 10 radius corners on the group, 16 side margin,
  section header uppercase 13 secondaryLabel (iOS-style footnote caps),
  footers 13 secondary. Leading icons inside small rounded coloured squares
  are the iOS Settings look and are welcome.
- Detail screens (album / playlist / group): big centered art (≈ 60-70% width,
  10 radius, soft shadow), title 22 bold centered, subtitle in accent 20,
  meta 13 secondary, then two side-by-side pill buttons Play and Shuffle,
  then the track list (album-style rows may show track numbers).

## Now Playing (full screen)

- Background: colours from the artwork as a slow-moving blurred gradient (the
  existing gradient/blur backgrounds, Apple variant: heavily blurred,
  darkened, always dark-on-colour so foreground is white).
- Grabber pill at top (36x5, white 40%).
- Artwork: large, 10 radius, soft shadow, nearly full width (side margin
  ~28); it scales down (~85%) with a spring when paused, back up when playing.
- Below art: title 20-22 semibold white left aligned, artist 20 regular white
  60% below (tappable), on the right a star/favourite and an ellipsis button
  in a translucent circle.
- Scrubber: thin (4 pt) capsule track white 25%, fill white 70%, no thumb;
  grows taller (~10) while dragging; elapsed / remaining ("-1:23") times 12
  semibold white 50% under each end. Show the AutoMix/"Mixing" label or the
  audio quality badge centered between the times.
- Transport: three large glyphs (previous, play/pause, next) white, play/pause
  ~ 44-48 icon, no circular backgrounds, spaced evenly; brief press scale
  animation.
- Volume-row equivalent (Android has no app volume slider requirement: keep
  existing secondary controls instead).
- Bottom row: lyrics (quote bubble), AirPlay-equivalent position is the
  AutoMix/transition button, queue (list) — white 60%, selected white with a
  translucent rounded background. Shuffle/repeat/sleep live in the queue view
  or ellipsis menu as in Apple Music, or stay as a small row if moving is too
  invasive.

## Lyrics (Apple style)

- Shown over the same art-coloured animated background as Now Playing.
- Lines: large bold (≈ 30-34 w800) left aligned, white; the active line
  full white, upcoming/past lines white ~35% and slightly blurred (ImageFilter
  blur 1-2 px on non-active lines is the Apple look, optional if costly).
  Active line scrolls to about one third from the top with a smooth spring.
  Tap a line to seek. Instrumental gaps show three pulsing dots.
- Small header: mini art + title/artist; bottom: thin scrubber + transport as
  on Now Playing.
- The screen must always follow the currently playing track (not the track it
  was opened with) and its transport must control the actual player.
