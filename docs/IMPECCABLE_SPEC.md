# TG Music - Impeccable polish pass (critique + implementation spec)

Audience: a junior implementer who should make NO design decisions. Everything below is decided. Pick the simplest reading if something is ambiguous.

Sources: Impeccable v4.5.2 (`.claude/skills/impeccable`): SKILL.md, android.md, operate.md, critique.md, polish.md, craft-floor.md, audit.native.md, init.md, document.md. Product context is in `PRODUCT.md`, the design system as it should be is in `DESIGN.md` (both repo root). Read both before starting; DESIGN.md "Do's and Don'ts" are acceptance rules.

Foundation (do not change): Material 3 Expressive, Dynamic Color, `material_new_shapes`, springs in `expressive_motion.dart`, shape scale in `expressive_shapes.dart`. This is polish, not a redesign.

Rules for the implementer:
- `export PATH=/home/claude/.flutter-sdk/bin:$PATH`; run `flutter analyze` and `flutter test` after each step; fix everything.
- Presentation only. Do not change providers, services, or behavior except where a step says so.
- Another worker is editing `lib/player/**`, `lib/telegram/download_service.dart`, and `lib/ui/screens/now_playing_screen.dart` (download status line, error container with Retry) and adding a Diagnostics screen in Settings. Steps 2, 7, 8 touch `now_playing_screen.dart`: do them AFTER that worker finishes, rebase on their file, and keep their status line/error container (see "Slots" in step 7). If that file still has uncommitted edits by someone else, skip steps 7 and the Now Playing part of 2 and report it.
- Verification at the end: build, install, capture dark + light, font scale 1.3, "Remove animations" on (see Verify section).

---

## Part 1: Critique

Method: DEGRADED single-context (no sub-agent tool used in this run; `impeccable detect` launcher not run because it downloads a binary; the detector's web rules do not apply to Flutter anyway). Evidence: all `lib/ui/**` source, `lib/main.dart`, theme files, two real-device screenshots (2FA login, Now Playing), plus grep sweeps for hex colors, hand-set font sizes, reduce-motion, semantics, tabular figures. No emulator available; nothing below was run on a device by me.

Mode: Operate (task-completing app UI). Platform: android (android.md loaded).

### Design Health Score (Nielsen, all 10 apply): 24/40, "acceptable, significant improvements needed"

| # | Heuristic | Score | Key issue |
|---|-----------|-------|-----------|
| 1 | Visibility of system status | 2 | Buffering turns the play button into an unlabeled morphing blob (visible in the Now Playing screenshot: seek bar flat at 0:00, blob where the play button was). No per-track download/failed status on Now Playing yet (in flight). |
| 2 | Match real world | 3 | "Up next · 1715" puts a meaningless count on a primary button. Song search bar is shown on Artists/Albums/Genres/Chats where it does not search those. |
| 3 | User control and freedom | 3 | Back and sheets are fine. Predictive back is not enabled in the manifest. |
| 4 | Consistency and standards | 2 | Three list vocabularies: Songs rows are individual cards, Artists/Chats are bare ListTiles, Settings is a grouped container. Two controls open the same queue sheet. |
| 5 | Error prevention | 3 | Download-all and log-out are confirmed. Log-out confirm is not styled as destructive. |
| 6 | Recognition rather than recall | 3 | Labels shown on nav; filters visible. Cloud glyph on every undownloaded row is noise, not information. |
| 7 | Flexibility and efficiency | 2 | No "Shuffle all" on a 1,700-song library; no swipe/quick actions; no wide-screen layout. |
| 8 | Aesthetic and minimalist design | 2 | Every Home tab spends about 130 dp on a 36 sp title (duplicating the nav label), a search bar and a filled-tonal gear before content. Songs toolbar is a pill containing chips and two tonal buttons. Each row is a card (1,700 same-size cards). |
| 9 | Error recovery | 2 | Errors are snackbars or full-screen pages; no inline recovery on the item that failed (being added now). |
| 10 | Help and documentation | 2 | Empty states describe the fix but have no button to do it ("Pick chats in Settings"). |
| **Total** | | **24/40** | |

Native audit (audit.native.md dimensions, /20): Accessibility 2, Performance 3, Theming 3, Platform conformance 3, Adaptivity 1 = 12/20.

### Design Specificity Verdict
Mostly category-standard M3 Expressive. What is authored: the cookie-shaped cover, the burst login badge, the morphing play button, and the wavy seek bar. These are good and must be kept. What is generic: Home chrome, list rows, Settings, empty states. The splash/login brand mark is two different things (plain `Icons.music_note` vs a burst badge). Biggest missed opportunity for product character: the chat-as-source mechanism is invisible in the UI (nothing says a track came from a chat; the Chats tab is the only trace). Out of scope for this pass; noted in Questions.

Deterministic scan (manual grep, no detector): zero hard-coded `Color(0x..)`/`Colors.x` except `Colors.transparent` (good); `fontSize` hand-set only for the flag emoji and in theme button/nav styles (acceptable); no `disableAnimationsOf` anywhere (fail); no `tabularFigures` (fail); `Semantics` only on the play button and seek bar (partial); no `enableOnBackInvokedCallback` in the manifest (fail).

### What's working
1. Role-based color with correct dynamic-color conversion and a vibrant fallback; no hex in screens. The Now Playing wash (PrimaryContainer 0.55 to surface) is cohesive on device.
2. The cookie cover plus the circle-to-cookie Hero morph is the right single authored moment; the wavy seek bar adds a second that is tied to real state (playing).
3. Sensible Operate-mode structure: 5-tab NavigationBar, mini player above it, filters visible, confirmations on destructive actions, `AsyncBody` with retry.

### Priority issues
- **[P1] Buffering state hides the play button.** Screenshot: the play slot shows a 56 dp morphing blob with no glyph while the track is buffering. It reads as a broken/mid-animation button, is smaller than the 88 dp slot (layout jump), and tapping semantics are unclear. Fix: keep the 88 dp button, make its container the loader, keep the glyph. (Step 2.) Suggested: /impeccable harden.
- **[P1] Reduce Motion is ignored.** Wavy seek bar loops forever, `ExpressiveLoader` loops forever and rotates, play button morph and the route spring always run. Android "Remove animations" must give a calm alternative. (Step 1.) Suggested: /impeccable adapt.
- **[P1] Accessibility gaps.** Seek bar announces only a percent with no way to adjust; mini player is an unlabeled tap area; shuffle/repeat state is color only (no selected semantics); durations are not tabular so they jitter while playing; track-row status icon has only a tooltip. (Steps 3, 6, 9.) Suggested: /impeccable audit then polish.
- **[P1] Home chrome costs vertical space and lies about search.** Title (duplicates nav label) + search + gear on every tab; the search only searches songs. (Step 4.) Suggested: /impeccable distill, layout.
- **[P2] Redundant and noisy lists.** Row-per-card for 1,700 songs; cloud icon on every undownloaded row; subtitle repeats the title ("Naaji · -0-" for a track titled "-0-"); Songs toolbar is a pill with two tonal buttons. Two queue entry points on Now Playing, one showing "1715". (Steps 5, 7.) Suggested: /impeccable distill, clarify.
- **[P2] Login on a small viewport.** With the keyboard open the 144 dp badge is clipped under the status bar (screenshot), the 36 sp title wraps to two lines, the password hint is separated from the field, and errors are plain red text with no announcement. (Step 8.)
- **[P2] Adaptivity = 1/4.** Phone layout only: bottom bar and 2-column grid are stretched on tablets/foldables. (Step 12.)

### Persona red flags
- **Power user with a 1,700-song library (Alex):** no Shuffle all, no way to start playback without picking a row; search bar present on tabs where it is inert; Songs toolbar eats width with two tonal buttons.
- **TalkBack user (Sam):** cannot scrub the seek bar by increments; mini player has no single announcement ("Now playing X, opens player"); shuffle/repeat on-off is only visual; durations read fine but the cloud/check glyph has no accessible label.
- **Commuter on flaky data (Jordan):** while a song buffers the play button becomes a blob with no explanation; a failed download currently gives a snackbar that vanishes (inline error + Retry is being added, spec'd below so it matches the system).
- **Persian-language listener (project persona):** titles are RTL; `Row`/`Column` use `crossAxisAlignment.start` which follows text direction, fine, but the Now Playing `Naaji · -0-` line and ellipsizing with mixed scripts must be tested; the status line/error text in the new slots must not use fixed `Alignment.centerLeft`.

### Minor observations
- Search suggestions use a generic note icon instead of the cover; Group detail has no cover/art header.
- Splash and Error screens use a plain icon; login uses a burst badge: unify.
- `ChatsTab`/`GroupListTile` use bare `ListTile` with default 16 dp padding while TrackTile uses 12 dp outer + 16 dp inner: a 4 dp misalignment between tabs.
- Country-field InkWell has radius 4 against a 20 dp input shape (ripple pokes out of the corners).
- Album grid uses a fixed 2 columns.
- Log out dialog confirm is a normal filled button.

### Questions to consider
- What if a song's source chat was visible (a small chat chip on the row or Now Playing)? That is the product's real differentiator.
- Does the Songs tab need its own header at all if the nav bar already names it?
- Should shuffle-all be the one FAB of the app?

---

## Part 2: Implementation spec (one pass, priority order)

Order: Craft-floor fixes (steps 1 to 3), then highest-impact (4 to 9), then polish (10 to 13). Touch only the files named.

### Step 0. Shared helpers (create/modify first)

`lib/ui/util/format.dart`: append
```dart
import 'package:flutter/painting.dart' show FontFeature;
import '../../core/models/track.dart';

/// Tabular figures so changing digits do not jitter (durations, counters).
const tabularFigures = [FontFeature.tabularFigures()];

/// "Artist · Album"; album is dropped when unknown or the same as the title.
String trackSubtitle(Track t) {
  final parts = <String>[t.artist];
  final album = t.album.trim();
  if (album.isNotEmpty &&
      album != Track.unknownAlbum &&
      album.toLowerCase() != t.title.trim().toLowerCase()) {
    parts.add(album);
  }
  return parts.join(' · ');
}
```
(Move the new `import` lines to the top of the file with the existing import.)

`lib/ui/theme/expressive_motion.dart`: append
```dart
import 'package:flutter/widgets.dart';

/// True when the user turned on "Remove animations" (or accessibility
/// navigation asks for it). Loops stop and springs become instant/cross-fades.
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;
```
(Use `MediaQuery.disableAnimationsOf(context)` if `maybeDisableAnimationsOf` does not exist on the installed Flutter; both are fine.)

New file `lib/ui/widgets/brand_mark.dart` (shared splash/login/error badge):
```dart
import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/expressive_shapes.dart';

/// The TG Music badge: a soft-burst container with a note. Decorative.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 144});
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: ClipPath(
          clipper: PolygonClipper(MaterialShapes.softBurst),
          child: ColoredBox(
            color: scheme.primaryContainer,
            child: Icon(Icons.music_note_rounded,
                size: size * 0.44, color: scheme.onPrimaryContainer),
          ),
        ),
      ),
    );
  }
}
```

### Step 1. Honor Remove animations (P1, craft floor: motion)

**`lib/ui/widgets/wavy_seek_bar.dart`** (state class). Replace `initState`/`didUpdateWidget` logic with a single sync method:
```dart
bool _reduce = false;
bool get _animate => widget.playing && !_reduce;

@override
void didChangeDependencies() {
  super.didChangeDependencies();
  final r = reduceMotion(context);
  if (r != _reduce) {
    _reduce = r;
    _sync();
  }
}

@override
void didUpdateWidget(WavySeekBar old) {
  super.didUpdateWidget(old);
  if (old.playing != widget.playing) _sync();
}

void _sync() {
  if (_animate) {
    _phase.repeat();
    _amp.forward();
  } else if (_reduce) {
    _phase.stop();
    _amp.value = 0; // flat line, no animation
  } else {
    _amp.reverse().whenComplete(() {
      if (mounted && !_animate) _phase.stop();
    });
  }
}
```
Remove the old `if (widget.playing) _phase.repeat();` from `initState` (keep `super.initState()`; `didChangeDependencies` runs right after and starts it). Import `../theme/expressive_motion.dart`.

**`lib/ui/widgets/expressive_loader.dart`**: add `bool _reduce = false;` and
```dart
@override
void didChangeDependencies() {
  super.didChangeDependencies();
  final r = reduceMotion(context);
  if (r != _reduce) {
    _reduce = r;
    if (r) {
      _c.stop();
    } else {
      _c.repeat();
    }
  }
}
```
In `build`: when `_reduce`, return the static shape with a gentle pulse substitute (none): `ClipPath(clipper: PolygonClipper(MaterialShapes.softBurst), child: ColoredBox(color: color))` inside the same Semantics/SizedBox. Keep `Semantics(label: 'Loading')` (change to `'Loading'` with `liveRegion: false`). Remove the controller's `..repeat()` initializer suffix only if it causes a double-start; `repeat()` twice is harmless, keep it.

**`lib/ui/widgets/expressive_play_button.dart`**: in `didUpdateWidget`:
```dart
if (old.playing != widget.playing) {
  if (reduceMotion(context)) {
    _shape.value = widget.playing ? 1 : 0;
  } else {
    widget.playing ? _shape.forward() : _shape.reverse();
  }
}
```
**`lib/ui/theme/expressive_route.dart`** `buildTransitions`: first line
```dart
if (reduceMotion(context)) {
  return FadeTransition(opacity: animation, child: child);
}
```
**`lib/ui/screens/home_screen.dart`**: the title `AnimatedSwitcher` duration becomes `reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 250)`.

### Step 2. Play button never disappears while buffering (P1)

Rewrite `ExpressivePlayButton` (`lib/ui/widgets/expressive_play_button.dart`) so it has a `loading` flag, uses `AnimatedIcon`, and a single Semantics node:

- Constructor: add `this.loading = false` / `final bool loading;`.
- Replace the `Semantics` + `GestureDetector` `child` tree body with:
```dart
return Semantics(
  button: true,
  label: widget.loading
      ? 'Loading, ${widget.playing ? 'pause' : 'play'}'
      : (widget.playing ? 'Pause' : 'Play'),
  excludeSemantics: true,
  onTap: widget.onPressed,
  child: GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapDown: (_) => _press.forward(),
    onTapUp: (_) => _press.reverse(),
    onTapCancel: () => _press.reverse(),
    onTap: widget.onPressed,
    child: ScaleTransition(
      scale: _scale,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (widget.loading)
              ExpressiveLoader(size: widget.size, color: scheme.primary)
            else
              ClipPath(
                clipper: MorphClipper(_morph, _shapeT),
                child: ColoredBox(
                    color: scheme.primary,
                    child: SizedBox(width: widget.size, height: widget.size)),
              ),
            AnimatedIcon(
              icon: AnimatedIcons.play_pause,
              progress: _shape, // 0 = play, 1 = pause; same controller as the morph
              size: widget.size * 0.45,
              color: scheme.onPrimary,
            ),
          ],
        ),
      ),
    ),
  ),
);
```
(import `expressive_loader.dart`.) `_shape` is the controller already driven by `didUpdateWidget`.
- **Remove the `Tooltip`** wrapper at the call site in Now Playing (it duplicates the semantics label); keep long-press-free.
- **Now Playing** (`now_playing_screen.dart`) replace the `state.buffering ? SizedBox(88..ExpressiveLoader(56)) : Tooltip(...)` ternary with one widget:
```dart
ExpressivePlayButton(
  size: 88,
  playing: state.playing,
  loading: state.buffering,
  onPressed: () => player.togglePlay(),
),
```
- **Mini player** (`mini_player.dart`): replace the `if (state.buffering) ... else ExpressivePlayButton(size: 48 ...)` with `ExpressivePlayButton(size: 48, playing: state.playing, loading: state.buffering, onPressed: ...)`. Remove the now-unused `expressive_loader.dart` import there.
- Result: the button always keeps its 88/48 dp slot (no layout jump), the glyph stays, the container is the morphing loader, semantics says "Loading, play/pause".
- Test: extend `test/ui/expressive_widgets_test.dart` with `expect(find.byType(AnimatedIcon), findsOneWidget)` for `ExpressivePlayButton(playing: false, loading: true, ...)`. Use `pump()` (not `pumpAndSettle`) because the loader loops.

### Step 3. Accessibility and numerals (P1)

1. **Tabular figures.** Durations/counters use `style: theme.textTheme.labelMedium?.copyWith(color: ..., fontFeatures: tabularFigures)` in: `now_playing_screen.dart` (both time labels), `track_tile.dart` (duration), `queue_sheet.dart` (count label), `group_detail_screen.dart` (summary), `sync_banner.dart` (found/added line).
2. **Time labels bigger.** On Now Playing use `labelLarge` (14sp, w700) instead of `labelMedium` for the two time texts.
3. **Seek bar semantics.** In `wavy_seek_bar.dart` add constructor params `this.semanticValue`, `this.onIncrease`, `this.onDecrease` (`String?`, `VoidCallback?`, `VoidCallback?`) and use:
```dart
Semantics(
  slider: true,
  label: 'Seek',
  value: widget.semanticValue ??
      '${(widget.value / (widget.max == 0 ? 1 : widget.max) * 100).round()}%',
  onIncrease: widget.onIncrease,
  onDecrease: widget.onDecrease,
  child: ...
```
   In Now Playing pass:
```dart
semanticValue:
    '${formatDuration(Duration(milliseconds: position.round()))} of ${formatDuration(state.duration)}',
onIncrease: total > 0
    ? () => player.seek(Duration(
        milliseconds: (position + 10000).clamp(0, max).round()))
    : null,
onDecrease: total > 0
    ? () => player.seek(Duration(
        milliseconds: (position - 10000).clamp(0, max).round()))
    : null,
```
4. **Shuffle/repeat selected semantics.** In `_ModeButton` replace the active/inactive ternary with a single toggle:
```dart
return IconButton(
  tooltip: tooltip,
  iconSize: 24,
  isSelected: active,
  icon: Icon(icon),
  selectedIcon: Icon(icon),
  style: IconButton.styleFrom(
    backgroundColor: active ? scheme.secondaryContainer : null,
    foregroundColor: active ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
  ),
  onPressed: onPressed,
);
```
   (get `scheme` from `Theme.of(context).colorScheme`). Secondary container is calmer than a primary fill and leaves primary for play (One Voice Rule).
5. **Mini player semantics.** In `mini_player.dart` set `InkWell(excludeFromSemantics: true, ...)` and wrap the cover+text group (the `Expanded` column and Hero cover, i.e. the left part of the Row) in
```dart
Semantics(
  button: true,
  label: 'Now playing: ${track.title}, ${track.artist}. Open player',
  onTap: () => openNowPlaying(context),
  excludeSemantics: true,
  child: Row(children: [ /* Hero cover, SizedBox(12), Expanded(Column) */ ]),
)
```
   Place that `Row` inside an `Expanded` in the existing outer Row so play/next stay separate nodes. Mini progress strip: `color: scheme.onPrimaryContainer`, `backgroundColor: scheme.onPrimaryContainer.withValues(alpha: 0.2)` (primary on primaryContainer fails 3:1). Wrap it in `ExcludeSemantics`.
6. **Seek track contrast.** In `wavy_seek_bar.dart` the inactive color `scheme.primary.withValues(alpha: 0.24)` becomes `scheme.primary.withValues(alpha: 0.32)`.
7. **Android back.** In `android/app/src/main/AndroidManifest.xml` add `android:enableOnBackInvokedCallback="true"` to the `<application>` tag. In `main.dart`, before `runApp` calls (both), add `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);` (import `package:flutter/services.dart`). The existing screens already use SafeArea/NavigationBar; do not add extra padding.

### Step 4. Home chrome (P1) - `lib/ui/screens/home_screen.dart`

1. Title: `Theme.of(context).textTheme.headlineMedium` instead of `displaySmall`. Header row padding `EdgeInsets.fromLTRB(20, 8, 8, 0)`.
2. Settings button: plain `IconButton(tooltip: 'Settings', icon: const Icon(Icons.settings_outlined), ...)` (not `filledTonal`; a tonal 48 dp circle competes with content).
3. Search only on Songs. Replace the search `Padding(... _SongSearch())` with
```dart
AnimatedSize(
  duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 200),
  curve: Curves.easeOutCubic,
  alignment: Alignment.topCenter,
  child: _index == 0
      ? const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: _SongSearch(),
        )
      : const SizedBox(width: double.infinity),
),
```
   (IndexedStack already keeps tab state.) The Artists/Albums/Genres/Chats tabs now start about 72 dp higher.
4. Search suggestion row: in `_SearchResult` replace `leading: const Icon(Icons.music_note)` with `leading: CoverArt(path: track.coverPath, size: 40, radius: Corners.m)` (imports `../widgets/cover_art.dart`, `../theme/expressive_shapes.dart`); subtitle uses `trackSubtitle(track)`; remove nothing else.
5. Keep the `NavigationBar` + `MiniPlayer` column as is (width < 600; see step 12 for wider).

### Step 5. Songs tab: flat toolbar, Shuffle FAB, flat rows (P2 high impact)

**`lib/ui/screens/songs_tab.dart`**
1. `_Toolbar`: remove the outer `Material(StadiumBorder)` and its `Padding(8,6)`. Result is `Padding(EdgeInsets.fromLTRB(16, 0, 8, 8), child: Row(...))` with the two `FilterChip`s (keep `StadiumBorder`, `side: BorderSide.none`; selected chips get `showCheckmark: false` since the avatar shows state, so also set `avatar` to `Icon(Icons.check, size: 18)` when selected, i.e. `avatar: Icon(query.favoritesOnly ? Icons.check : Icons.favorite_outline, size: 18)`; same for Downloaded). Direction button: plain `IconButton` (not `filledTonal`). Sort `PopupMenuButton` unchanged.
2. Shuffle FAB. Make `SongsTab` body a `Stack`:
```dart
return Stack(
  children: [
    Column(children: [ _Toolbar(query: query), Expanded(child: /* existing AsyncBody */) ]),
    if ((tracks.value ?? const []).isNotEmpty)
      Positioned(
        right: 16,
        bottom: 16,
        child: FloatingActionButton.extended(
          heroTag: 'shuffle-all',
          onPressed: () {
            final list = tracks.value!;
            final player = ref.read(playerServiceProvider);
            player.setShuffle(true);
            player.playQueue(list, startIndex: Random().nextInt(list.length));
          },
          icon: const Icon(Icons.shuffle_rounded),
          label: const Text('Shuffle'),
        ),
      ),
  ],
);
```
   (`import 'dart:math';`.) Mirrors `GroupDetailScreen.play(shuffle: true)`. It is the one FAB in the app. Give the list `padding: const EdgeInsets.only(bottom: 88)` so the last row clears it. Default FAB shape/color from the theme (primary container); do not restyle.

**`lib/ui/widgets/track_tile.dart`** (flat rows; this file is also used by queue and group detail)
1. `Material(color: isCurrent ? scheme.secondaryContainer : Colors.transparent, ...)`; keep `RoundedRectangleBorder(Corners.lg)`, outer padding `EdgeInsets.symmetric(horizontal: 8, vertical: 1)` (8, not 12, so rows align with the 16 dp ListTile inset of other tabs).
2. Subtitle: `Text(trackSubtitle(track), maxLines: 1, overflow: TextOverflow.ellipsis)`.
3. Current marker: wrap the cover in a `Stack` when `isCurrent`:
```dart
leading: Stack(
  alignment: Alignment.center,
  children: [
    CoverArt(path: track.coverPath, size: 52, radius: Corners.l),
    if (isCurrent)
      Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: theme.colorScheme.scrim.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(Corners.l),
        ),
        child: Icon(Icons.graphic_eq_rounded,
            color: theme.colorScheme.onPrimary /* white-ish on scrim */),
      ),
  ],
),
```
   Use `Colors.white` is NOT allowed; `onPrimary` over a scrim is fine in both themes only if primary is dark-on-light. To be safe use `theme.colorScheme.surface` as the icon color and `theme.colorScheme.onSurface.withValues(alpha: 0.55)` as the overlay background (inverse pair, always contrasting).
4. Trailing: delete the "cloud_outlined / Not downloaded" branch. Keep: favorite dot, duration (tabular), and only when `track.isDownloaded` a 16 dp `Icons.download_done_rounded` in `onSurfaceVariant` wrapped in `Semantics(label: 'Downloaded', child: ...)` (no Tooltip needed). Downloading progress indicator unchanged (use the `ExpressiveLoader(size: 20)` / determinate indicator as now). Keep More button.
5. Do NOT add a card border or color to the favorite dot; it stays `colorScheme.error`.

Queue sheet (`queue_sheet.dart`) title row: `Text('Up next', style: headlineSmall)`; leave rows as `TrackTile`.

### Step 6. Empty, loading, brand (P2)

1. **`message_view.dart`**: icon container: wrap the 48 dp icon in a 96 dp `DecoratedBox(shape circle? )` NO. Keep as is; only change title style to `titleMedium` (already) and ensure `action` is present (below).
2. **Empty actions.** `songs_tab.dart` empty state: when no filters, add
```dart
action: FilledButton.tonal(
  onPressed: () => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const ChatPickerScreen()),
  ),
  child: const Text('Choose chats'),
),
```
   and change message to `'Choose the chats that contain your music.'` (import `chat_picker_screen.dart`). `groups_tab.dart` empty message stays, add the same action (convert to the shared pattern; import it too).
3. **Skeleton rows instead of the centered spinner for lists.** Add `lib/ui/widgets/list_skeleton.dart`:
```dart
import 'package:flutter/material.dart';

/// Placeholder rows shown while a library list loads.
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({super.key, this.rows = 8});
  final int rows;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.surfaceContainerHigh;
    Widget bar(double w, double h) => Container(
        width: w, height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(h / 2)));
    return ExcludeSemantics(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: rows,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            Container(width: 52, height: 52, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(16))),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              bar(160 + (i % 3) * 30.0, 14), const SizedBox(height: 8), bar(100, 12),
            ])),
          ]),
        ),
      ),
    );
  }
}
```
   In `async_body.dart` add optional `final bool skeleton;` (default false) and use `loading: () => skeleton ? const ListSkeleton() : const Center(child: ExpressiveLoader(size: 56))`. Pass `skeleton: true` from `SongsTab`, `GroupsTab` (list mode), and `GroupDetailScreen`. Static (no shimmer), so nothing to gate on reduce motion.
4. **Brand mark.** `splash_screen.dart`: replace the `Icon(Icons.music_note ...)` with `const BrandMark(size: 96)` and the `Text('TG Music', headlineSmall)` with `headlineMedium`. `login_screen.dart` (step 8) uses `BrandMark` too. `error_screen.dart` keeps its error icon (it signals failure; do not use the brand mark).

### Step 7. Now Playing (P2; after the other worker; file `now_playing_screen.dart`)

Keep their additions. Final vertical order of the Column children, with exact gaps:

1. `SizedBox(height: 8)`, cover (`Expanded`, unchanged).
2. `SizedBox(height: 24)`, `_TrackInfo` (title headlineMedium max 2 lines; subtitle line uses `trackSubtitle(track)` instead of `'${track.artist} · ${track.album}'`; favorite button unchanged).
3. **Slot A (their download status line / error container).** Directly under `_TrackInfo`, `SizedBox(height: 12)`, then an `AnimatedSize(duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 200), alignment: Alignment.topCenter, child: <status or error or SizedBox(width: double.infinity)>)`. The slot collapses to 0 when there is nothing to say (do not reserve height; the seek bar rises). Styling both pieces must follow DESIGN.md "Status and errors":
   - Status line: `Row(mainAxisSize: min)` [16 dp leading `ExpressiveLoader(size: 16)` or `Icons.download_rounded` size 16] + `SizedBox(width: 8)` + `Text('Downloading · 42%', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant, fontFeatures: tabularFigures))`. Left-aligned using `Align(alignment: AlignmentDirectional.centerStart, ...)` (not `Alignment.centerLeft`, RTL).
   - Error container: `Material(color: scheme.errorContainer, borderRadius: BorderRadius.circular(Corners.l))` with `Padding(EdgeInsets.fromLTRB(16, 8, 8, 8))`, `Row` [`Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer)`, `SizedBox(12)`, `Expanded(Text(message, style: bodyMedium?.copyWith(color: scheme.onErrorContainer), maxLines: 3))`, `TextButton(style: TextButton.styleFrom(foregroundColor: scheme.onErrorContainer, minimumSize: const Size(64, 48)), onPressed: onRetry, child: const Text('Retry'))`]. Wrap in `Semantics(liveRegion: true, container: true)`. Message is already a friendly sentence (from `friendlyError`); never show raw codes here (the Diagnostics screen holds them).
4. `SizedBox(height: 8)`, `WavySeekBar` (step 3 params), time row (labelLarge, tabular).
5. `SizedBox(height: 8)`, transport row (play button from step 2; mode buttons from step 3). Unchanged sizing: play 88, prev/next 56x72, mode buttons 48.
6. `SizedBox(height: 16)`, **Up next pill, redesigned**, then `SizedBox(height: 16)`.

Queue entry point: delete the AppBar `actions:` queue `IconButton.filledTonal` and the `SizedBox(width: 8)`. Keep only the bottom pill, now informative instead of a count:
```dart
final next = (state.index + 1 < state.queue.length)
    ? state.queue[state.index + 1]
    : null;
...
FilledButton.tonalIcon(
  onPressed: () => showQueueSheet(context),
  icon: const Icon(Icons.queue_music_rounded),
  label: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 240),
    child: Text(
      next == null ? 'Up next' : 'Up next · ${next.title}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  ),
),
```
(`state.index` is the current queue index; it is already used in `queue_sheet.dart`.) Add the app bar `actions: const [SizedBox(width: 56)]` so the centered "Now playing" title stays optically centered next to the 48 dp leading button; the title text itself stays.

Do not change the gradient, cover, Hero, or morph.

### Step 8. Login (P2) - `lib/ui/screens/login_screen.dart`

Do not touch controllers, submit logic, or `ValueKey`s (the numeric-keyboard-on-password issue seen in the screenshot is already addressed by `ValueKey('login-password')` plus `TextInputType.text`; re-verify on device).

1. Badge shrinks with the keyboard:
```dart
final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
...
Center(
  child: AnimatedSize(
    duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 200),
    child: BrandMark(size: keyboardOpen ? 72 : 144),
  ),
),
SizedBox(height: keyboardOpen ? 12 : 24),
```
   Delete the inline `SizedBox(ClipPath(PolygonClipper...))` block and unused imports (`material_new_shapes`, `expressive_shapes` if unused).
2. Title style `theme.textTheme.headlineLarge` (32 sp) instead of `displaySmall` (36 sp, wraps to two lines on "Two-step verification" at 360 dp).
3. Move the hint onto the field: in `_passwordFields` add a `String hint` parameter, call `_passwordFields(hint)` from the `AuthWaitPassword(:final hint)` case, and set
```dart
decoration: InputDecoration(
  labelText: 'Password',
  helperText: hint.isEmpty ? null : 'Hint: $hint',
  ...
```
   The subtitle becomes just `'Your account is protected with a password.'` (no hint text).
4. Autofocus the active field on code and password steps: add `autofocus: true` to the `login-code` and `login-password` TextFields.
5. Error text as an announced container, replacing the plain `Text(_error!)`:
```dart
if (_error != null) ...[
  const SizedBox(height: 16),
  Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(Corners.l),
      ),
      child: Row(children: [
        Icon(Icons.error_outline_rounded, color: theme.colorScheme.onErrorContainer),
        const SizedBox(width: 12),
        Expanded(
          child: Text(_error!,
              style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onErrorContainer)),
        ),
      ]),
    ),
  ),
],
```
6. Country selector ripple: change `InkWell(borderRadius: BorderRadius.circular(4)` to `BorderRadius.circular(Corners.lg)`.
7. `_Spinner`: replace `CircularProgressIndicator(strokeWidth: 2.5)` with `ExpressiveLoader(size: 20, color: Theme.of(context).colorScheme.onPrimary)` (button label slot; already imported).
8. `ListView(shrinkWrap: true)` inside `Center` is OK; add `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag`.

### Step 9. Mini player and group tiles alignment (P2)

- `group_tile.dart` `GroupListTile`: use `contentPadding: const EdgeInsets.symmetric(horizontal: 20)`; subtitle bodySmall -> bodyMedium with `onSurfaceVariant` (ListTile's default subtitle color already; remove the `style:` argument to avoid the smaller 12 sp). Chats tab `ListTile`s: same `contentPadding`. Goal: 20 dp left edge on Artists, Chats and Songs rows (Songs: 8 outer + 16 inner = 24; set TrackTile `ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 12))` so cover sits at 20).
- `GroupCard` album tile: leave.
- `mini_player.dart`: bottom padding `EdgeInsets.fromLTRB(12, 0, 12, 8)` stays. Nothing else beyond step 3.

### Step 10. Settings (P3) - `lib/ui/screens/settings_screen.dart`

- Group it: first group (Music sources, Download all, Diagnostics [other worker adds this tile: put it here, icon `Icons.bug_report_outlined`, title `Diagnostics`, subtitle `Logs and connection details`], About), gap `SizedBox(height: 16)`, second group containing only Log out (destructive, own container, `groupedRadius(0, 1)`). Build each group with the existing `groupedRadius(i, count)` loop, extracted into a helper `Widget _group(List<Widget> tiles)`.
- Both confirm dialogs: Log out confirm button `FilledButton(style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error, foregroundColor: theme.colorScheme.onError), ...)`.
- The Diagnostics screen (other worker): app bar `AppBar(title: 'Diagnostics', actions: [IconButton(tooltip: 'Copy', icon: Icons.copy_rounded, ...)])`; body a scroll view with `Card.filled`/`surfaceContainerLow` container (28 dp radius, 16 dp padding) holding `SelectableText` in `theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')` (monospace is allowed here: it is log data); no color-coding beyond `error` for error lines; a `FilledButton.tonalIcon` 'Copy all' only if there is no app bar action; a snackbar 'Copied' on copy.

### Step 11. Group detail header (P3) - `lib/ui/screens/group_detail_screen.dart`

Replace the text-only header with a row: 96 dp cover + metadata + buttons.
```dart
final cover = (list != null && list.isNotEmpty) ? list.first.coverPath : null;
...
Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    CoverArt(path: cover, size: 96, shape: MaterialShapes.cookie9Sided, icon: Icons.album),
    const SizedBox(width: 16),
    Expanded(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (subtitle != null) Text(subtitle!, style: theme.textTheme.titleSmall),
        Text(summaryText, style: bodyMedium w/ onSurfaceVariant, fontFeatures: tabularFigures),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [ /* Play FilledButton.icon, Shuffle OutlinedButton.icon unchanged */ ]),
      ],
    )),
  ],
)
```
(`import 'package:material_new_shapes/material_new_shapes.dart';` and `../widgets/cover_art.dart`.) The `Wrap` keeps both buttons on screen at font scale 1.3.

### Step 12. Wide windows (P3 adaptivity) - `home_screen.dart`, `groups_tab.dart`

- Extract the 5 destinations to a top-level const list of records `(IconData icon, IconData selected, String label)` and build both bar and rail from it.
- In `build`, wrap in `LayoutBuilder`; when `constraints.maxWidth >= 600` return:
```dart
Scaffold(
  body: SafeArea(
    child: Row(children: [
      NavigationRail(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        labelType: NavigationRailLabelType.all,
        destinations: [for (final d in _destinations)
          NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3))],
      ),
      Expanded(child: Column(children: [ Expanded(child: content), const MiniPlayer() ])),
    ]),
  ),
)
```
  where `content` is the existing header + search + sync banner + IndexedStack column. Compact layout is unchanged.
- `groups_tab.dart` grid: `SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.78)` instead of `FixedCrossAxisCount(2)` (still 2 columns at 360 dp).

### Step 13. Cleanups

- Remove imports/classes that became unused (`expressive_loader.dart` in `mini_player.dart`, `material_new_shapes` in `login_screen.dart`, etc.); `flutter analyze` must be clean.
- `README.md`: no change.
- Do not add new dependencies.

---

## Verify (one batched round, then fix once, then at most one confirm round)

Evidence source must be stated in the report (emulator vs device). Commands, from android.md:
```sh
flutter build apk --dart-define-from-file=dart_defines.json && adb install -r build/app/outputs/flutter-apk/app-release.apk
adb exec-out screencap -p > /tmp/shot.png
adb shell cmd uimode night yes   # and no
adb shell settings put system font_scale 1.3   # restore 1.0
adb shell settings put global animator_duration_scale 0   # Remove animations; restore 1
```
Capture for dark and light: Home/Songs, Artists tab (no search bar), Now Playing playing, Now Playing buffering (airplane mode, play an undownloaded song), Now Playing with the error container, login password with keyboard open, Settings, group detail. Check by eye: buffering shows the loader-shaped button with a glyph; wave/loader stop with animation scale 0; TalkBack reads the mini player once and the seek bar as "1:02 of 3:05"; no text clipped at 1.3; 48 dp targets; edge-to-edge insets.

Tests: `flutter analyze` clean, `flutter test` green (update `test/ui/expressive_widgets_test.dart` for the new `ExpressivePlayButton` API; add one test that `trackSubtitle` drops an album equal to the title and the unknown album).

## Out of scope (do not do)
Source-chat chip on rows, custom fonts, new navigation structure, queue swipe actions, album-art-derived color, changing player behavior, light/dark theme palette changes.
