import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../player/player_service.dart' show PlayerService, PlayerSnapshot;
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../screens/now_playing_screen.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/oneui_style.dart';
import 'glass/expand_route.dart';
import 'glass/glass_motion.dart';
import 'glass/liquid_glass.dart';
import '../../player/stereo_pan.dart';
import '../../state/preview_swipe_provider.dart';
import '../../state/stereo_swipe_provider.dart';
import 'swipe_previews.dart';
import 'track_swipe.dart';

/// Bar above the navigation bar, shown only while something is queued.
///
/// Gestures: swipe left for next track, swipe right for previous, swipe up to
/// open Now Playing. Taps and the buttons behave as before.
///
/// The swipe up is interactive: Now Playing is shown in an overlay entry whose
/// top edge follows the finger (a route cannot be used while the finger is
/// down: pushing one makes the Navigator cancel the active pointers). Past
/// [_openFraction] of the height, or on a fast fling, it carries on to fully
/// open and is then swapped for the real route; otherwise it springs back and
/// is removed.
class MiniPlayer extends ConsumerStatefulWidget {
  const MiniPlayer({super.key, this.minimize = 0});

  /// 0 = full pill above the tab bar, 1 = compact pill sitting inline beside
  /// the minimised tab bar (the Home shell drives this).
  final double minimize;

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

/// Released past this fraction of the screen height, the page opens.
const double _openFraction = 0.25;

/// Or flung up faster than this (px/s).
const double _openVelocity = 700;

class _MiniPlayerState extends ConsumerState<MiniPlayer>
    with SingleTickerProviderStateMixin {
  /// Drives the reveal after release; its value is the shown height in px.
  late final AnimationController _anim = AnimationController.unbounded(
    vsync: this,
  )..addListener(() => _reveal?.value = _anim.value);

  /// The reveal the overlay page listens to (one per drag session).
  ValueNotifier<double>? _reveal;
  OverlayEntry? _entry;

  /// Reveal at the moment this drag started (non-zero when it grabs a page
  /// that is still springing back).
  double _base = 0;

  /// Invalidates animation callbacks of an earlier session.
  int _gen = 0;
  bool _dragging = false;

  /// The page is on its way to fully open; further drags are ignored.
  bool _opening = false;

  @override
  void dispose() {
    _gen++;
    _anim.dispose();
    _removeEntry();
    _reveal?.dispose();
    super.dispose();
  }

  void _removeEntry() {
    final entry = _entry;
    if (entry == null) return;
    _entry = null;
    entry.remove();
    entry.dispose();
  }

  /// Direction the drag committed to at touch slop (-1 up = open, 1 down =
  /// nothing). Held until release: a drag that starts downward can not turn
  /// into an open, and the reverse only cancels.
  int _lock = 0;

  void _onVerticalStart() {
    if (_opening) return;
    _lock = 0;
    _dragging = true;
    _gen++;
    _anim.stop();
    _base = _entry != null ? _anim.value : 0;
  }

  void _onVerticalUpdate(double total) {
    if (!_dragging) return;
    if (_lock == 0 && total != 0) _lock = total < 0 ? -1 : 1;
    if (_lock > 0) return;
    final height = MediaQuery.sizeOf(context).height;
    final reveal = (_base - total).clamp(0.0, height);
    if (_entry == null) {
      if (reveal <= 0) return; // downward so far: nothing to show
      final overlay = Navigator.of(context).overlay;
      if (overlay == null) return;
      FocusManager.instance.primaryFocus?.unfocus();
      _reveal?.dispose();
      final notifier = _reveal = ValueNotifier<double>(reveal);
      _anim.value = reveal;
      _entry = OverlayEntry(builder: (_) => NowPlayingScreen(reveal: notifier));
      overlay.insert(_entry!);
      return;
    }
    _anim.value = reveal;
  }

  void _onVerticalEnd(double velocity) {
    if (!_dragging) return;
    _dragging = false;
    if (_entry == null) return;
    final height = MediaQuery.sizeOf(context).height;
    final open =
        _anim.value >= height * _openFraction || velocity < -_openVelocity;
    if (open) HapticFeedback.selectionClick();
    open ? _open(height, -velocity) : _close(-velocity);
  }

  void _onVerticalCancel() {
    if (!_dragging) return;
    _dragging = false;
    if (_entry != null) _close(0);
  }

  /// Carries on at the release speed (at least a brisk minimum) until open,
  /// then hands the page over to a real route.
  Future<void> _open(double height, double upSpeed) async {
    _opening = true;
    final gen = ++_gen;
    if (!reduceMotion(context)) {
      final remaining = height - _anim.value;
      final speed = upSpeed > 1200 ? upSpeed : 1200.0;
      // A cancelled animation (the widget was disposed) just ends here.
      await _anim
          .animateTo(
            height,
            duration: Duration(
              milliseconds: (remaining / speed * 1000).clamp(80, 260).round(),
            ),
            curve: Curves.linear,
          )
          .catchError((Object _) {});
    }
    if (gen != _gen || !mounted) return;
    _anim.value = height;
    _opening = false;
    openNowPlayingInstantly(context);
    // The route paints the same page on its first frame; drop the overlay
    // copy once it is there so nothing blinks.
    WidgetsBinding.instance.addPostFrameCallback((_) => _removeEntry());
  }

  /// Springs back to hidden, then removes the overlay.
  Future<void> _close(double upVelocity) async {
    final gen = ++_gen;
    if (!reduceMotion(context)) {
      await _anim
          .animateWith(
            SpringSimulation(
              SpringDescription.withDampingRatio(
                mass: 1,
                stiffness: 420,
                ratio: 0.75,
              ),
              _anim.value,
              0,
              upVelocity,
            ),
          )
          .catchError((Object _) {});
    }
    if (gen != _gen || !mounted) return;
    _anim.value = 0;
    _anim.stop();
    _removeEntry();
  }

  final GlobalKey _cardKey = GlobalKey();

  /// Track the last committed swipe started from, and when.
  String? _swipeFromId;
  DateTime? _swipeAt;

  /// Key of what the Apple switcher shows. It changes with each song change
  /// except one a swipe already slid in (the neighbour became the content in
  /// place): keeping the key then means the switcher does not fade / slide
  /// the new song a second time.
  int _switchKey = 0;
  String? _lastTrackId;

  void _noteTrack(Track track) {
    if (_lastTrackId == track.id) return;
    final first = _lastTrackId == null;
    _lastTrackId = track.id;
    final from = _swipeFromId;
    final at = _swipeAt;
    final slid =
        from != null &&
        at != null &&
        from != track.id &&
        DateTime.now().difference(at) < const Duration(seconds: 2);
    _swipeFromId = null; // consumed: later changes animate normally
    if (first || !slid) _switchKey++;
  }

  Rect? _cardRect() {
    final box = _cardKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Apple style: Now Playing grows out of the pill (container transform) and
  /// shrinks back into it on close; the cover flies along as a Hero.
  void _openApple() {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push(
      ExpandFromRectRoute<void>(
        builder: (_) => const NowPlayingScreen(),
        origin: _cardRect,
        originRadius: lerpDouble(22, 27, widget.minimize)!,
      ),
    );
  }

  /// iOS 26 Apple Music pill: Liquid Glass capsule, 48 cover with a 6 radius,
  /// 15 medium title over a 13 secondary artist, play/pause and next glyphs
  /// and no progress bar. Tapping opens Now Playing from the pill. Song
  /// changes slide and fade the cover and text; play/pause morphs.
  /// [widget.minimize] shrinks it to the inline pill (smaller cover, no next).
  Widget _buildAppleCard(
    BuildContext context,
    AppleTokens t,
    Track track,
    PlayerSnapshot state,
    PlayerService player,
    Widget Function(Widget content) stage,
  ) {
    final m = widget.minimize.clamp(0.0, 1.0);
    final cover = lerpDouble(48, 38, m)!;
    _noteTrack(track);
    final reduce = reduceMotion(context);
    final info = Semantics(
      button: true,
      label: 'Now playing: ${track.title}, ${track.artist}. Open player',
      onTap: _openApple,
      excludeSemantics: true,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Previous track'): () =>
            player.skipToPrevious(),
      },
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.12, 0),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(_switchKey),
          child: AppleMiniRow(track: track, coverSize: cover, live: true),
        ),
      ),
    );
    return RepaintBoundary(
      child: Pressable(
        scale: 0.975,
        onTap: _openApple,
        builder: (context, pressed) => KeyedSubtree(
          key: _cardKey,
          child: LiquidGlass(
            radius: BorderRadius.circular(lerpDouble(22, 27, m)!),
            blur: 22,
            pressed: pressed,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(child: stage(info)),
                  IconButton(
                    tooltip: state.playing ? 'Pause' : 'Play',
                    color: t.label,
                    iconSize: 30,
                    icon: GlyphSwitcher(
                      child: state.buffering
                          ? SizedBox.square(
                              key: const ValueKey('buffering'),
                              dimension: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: t.label,
                              ),
                            )
                          : Icon(
                              state.playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              key: ValueKey(state.playing),
                            ),
                    ),
                    onPressed: () => player.togglePlay(),
                  ),
                  // Next folds away in the compact pill.
                  ClipRect(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: (1 - m).clamp(0.0, 1.0),
                      child: IgnorePointer(
                        ignoring: m > 0.5,
                        child: Opacity(
                          opacity: (1 - m * 1.5).clamp(0.0, 1.0),
                          child: IconButton(
                            tooltip: 'Next',
                            color: t.label,
                            iconSize: 30,
                            icon: const Icon(Icons.skip_next_rounded),
                            onPressed: () => player.next(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One UI pill: a rounded card (26 radius, card colour, soft shadow in light
  /// only) with the shared mini row, accent play/pause and next glyphs, and a
  /// thin 2 px accent progress line along the bottom inside the card. Tapping
  /// opens Now Playing. [widget.minimize] shrinks it to the inline pill.
  Widget _buildOneUiCard(
    BuildContext context,
    OneUiTokens t,
    Track track,
    PlayerSnapshot state,
    PlayerService player,
    Widget Function(Widget content) stage,
  ) {
    _noteTrack(track);
    final m = widget.minimize.clamp(0.0, 1.0);
    final height = lerpDouble(64, 56, m)!;
    final cover = lerpDouble(48, 38, m)!;
    final reduce = reduceMotion(context);
    void open() => openNowPlaying(context);
    final info = Semantics(
      button: true,
      label: 'Now playing: ${track.title}, ${track.artist}. Open player',
      onTap: open,
      excludeSemantics: true,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Previous track'): () =>
            player.skipToPrevious(),
      },
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.12, 0),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(_switchKey),
          child: MaterialMiniRow(track: track, coverSize: cover, live: true),
        ),
      ),
    );
    final total = state.duration.inMilliseconds;
    final progress = total <= 0
        ? 0.0
        : (state.position.inMilliseconds / total).clamp(0.0, 1.0);
    final radius = BorderRadius.circular(OneUiTokens.cardRadius);
    return RepaintBoundary(
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: t.isDark
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
          ),
          child: Material(
            key: _cardKey,
            color: t.card,
            shape: RoundedRectangleBorder(borderRadius: radius),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: InkWell(
                    excludeFromSemantics: true,
                    onTap: open,
                    child: Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                        lerpDouble(12, 8, m)!,
                        0,
                        4,
                        0,
                      ),
                      child: Row(
                        children: [
                          Expanded(child: stage(info)),
                          IconButton(
                            tooltip: state.playing ? 'Pause' : 'Play',
                            color: t.accent,
                            iconSize: 30,
                            icon: state.buffering
                                ? SizedBox.square(
                                    dimension: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: t.accent,
                                    ),
                                  )
                                : Icon(
                                    state.playing
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                            onPressed: () => player.togglePlay(),
                          ),
                          // Next folds away in the compact pill.
                          ClipRect(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              widthFactor: (1 - m).clamp(0.0, 1.0),
                              child: IgnorePointer(
                                ignoring: m > 0.5,
                                child: Opacity(
                                  opacity: (1 - m * 1.5).clamp(0.0, 1.0),
                                  child: IconButton(
                                    tooltip: 'Next',
                                    color: t.accent,
                                    iconSize: 30,
                                    icon: const Icon(Icons.skip_next_rounded),
                                    onPressed: () => player.next(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Inset by the corner radius so the clipped end never hides it.
                Positioned(
                  left: OneUiTokens.cardRadius,
                  right: OneUiTokens.cardRadius,
                  bottom: 0,
                  height: 2,
                  child: IgnorePointer(
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2,
                      backgroundColor: Colors.transparent,
                      color: t.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Material counterpart of the pill, in the same place and with the same
  /// content: a tonal M3 surface with the (shaped) cover, title over artist,
  /// play/pause and next. Tapping opens Now Playing; song changes slide and
  /// fade the cover and text. [widget.minimize] shrinks it to the inline pill.
  Widget _buildMaterialCard(
    BuildContext context,
    Track track,
    PlayerSnapshot state,
    PlayerService player,
    Widget Function(Widget content) stage,
  ) {
    _noteTrack(track);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final m = widget.minimize.clamp(0.0, 1.0);
    final cover = lerpDouble(44, 36, m)!;
    final height = lerpDouble(64, 56, m)!;
    final reduce = reduceMotion(context);
    void open() => openNowPlaying(context);
    final fg = scheme.onSecondaryContainer;
    final info = Semantics(
      button: true,
      label: 'Now playing: ${track.title}, ${track.artist}. Open player',
      onTap: open,
      excludeSemantics: true,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Previous track'): () =>
            player.skipToPrevious(),
      },
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.12, 0),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(_switchKey),
          child: MaterialMiniRow(track: track, coverSize: cover, live: true),
        ),
      ),
    );
    final total = state.duration.inMilliseconds;
    final progress = total <= 0
        ? 0.0
        : (state.position.inMilliseconds / total).clamp(0.0, 1.0);
    return RepaintBoundary(
      child: SizedBox(
        height: height,
        child: Material(
          key: _cardKey,
          color: scheme.secondaryContainer,
          elevation: 2,
          shadowColor: scheme.shadow.withValues(alpha: 0.3),
          surfaceTintColor: scheme.surfaceTint,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(height / 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: InkWell(
                  excludeFromSemantics: true,
                  onTap: open,
                  child: Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      lerpDouble(10, 8, m)!,
                      0,
                      6,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: stage(info)),
                        IconButton.filled(
                          tooltip: state.playing ? 'Pause' : 'Play',
                          style: IconButton.styleFrom(
                            backgroundColor: scheme.primary,
                            foregroundColor: scheme.onPrimary,
                            fixedSize: Size.square(lerpDouble(44, 40, m)!),
                          ),
                          icon: state.buffering
                              ? SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: scheme.onPrimary,
                                  ),
                                )
                              : Icon(
                                  state.playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                ),
                          onPressed: () => player.togglePlay(),
                        ),
                        // Next folds away in the compact pill.
                        ClipRect(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            widthFactor: (1 - m).clamp(0.0, 1.0),
                            child: IgnorePointer(
                              ignoring: m > 0.5,
                              child: Opacity(
                                opacity: (1 - m * 1.5).clamp(0.0, 1.0),
                                child: IconButton(
                                  tooltip: 'Next',
                                  color: fg,
                                  icon: const Icon(Icons.skip_next_rounded),
                                  onPressed: () => player.next(),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Inset by the pill's end radius so the clipped curve never hides it.
              Positioned(
                left: height / 2,
                right: height / 2,
                bottom: 4,
                height: 3,
                child: IgnorePointer(
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(2),
                    backgroundColor: Colors.transparent,
                    color: scheme.primary.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(stereoSwipeProvider); // applies the saved on/off to StereoPan
    ref.watch(previewSwipeProvider); // applies the saved on/off to PreviewPrefs
    final state = ref.watch(playerStateProvider);
    final track = state.current;
    if (track == null) return const SizedBox.shrink();

    final player = ref.read(playerServiceProvider);
    // Neighbours in play order, for the swipe preview.
    final next = state.nextTrack;
    final previous = state.previousTrack;
    final appleT = context.apple;
    final oneUiT = context.oneUi;
    final coverSize = appleT == null && oneUiT == null
        ? lerpDouble(44, 36, widget.minimize.clamp(0.0, 1.0))!
        : lerpDouble(48, 38, widget.minimize.clamp(0.0, 1.0))!;
    // Decode the covers at the size they are drawn at (the same size the
    // Hero flight to Now Playing draws), so no frame shows an undecoded cover.
    final coverPx = (coverSize * MediaQuery.devicePixelRatioOf(context))
        .round();
    precacheNeighborCover(context, track, coverPx);
    precacheNeighborCover(context, next, coverPx);
    precacheNeighborCover(context, previous, coverPx);
    final m = widget.minimize.clamp(0.0, 1.0);
    // Material floats 16 in from the edges; Apple and One UI use 12.
    final side = appleT == null && oneUiT == null ? 16.0 : 12.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        lerpDouble(side, 0, m)!,
        0,
        lerpDouble(side, 0, m)!,
        lerpDouble(8, 0, m)!,
      ),
      child: TrackSwipe(
        contentKey: track.id,
        springRelease: true,
        nextPreview: next == null
            ? null
            : MiniPlayerNeighbor(track: next, coverSize: coverSize),
        previousPreview: previous == null
            ? null
            : MiniPlayerNeighbor(track: previous, coverSize: coverSize),
        onDragProgress: (dx) {
          StereoPan.onDragProgress(dx);
          player.swipePreviewUpdate(dx);
        },
        onSwipeCommit: (_) {
          _swipeFromId = track.id;
          _swipeAt = DateTime.now();
          player.swipePreviewCommit();
        },
        onSettled: player.swipePreviewEnd,
        onNext: () => player.next(),
        onPrevious: () => player.skipToPrevious(),
        onVerticalDragStart: _onVerticalStart,
        onVerticalDragUpdate: _onVerticalUpdate,
        onVerticalDragEnd: _onVerticalEnd,
        onVerticalDragCancel: _onVerticalCancel,
        // Apple: the glass pill stays still and only its content slides.
        pinnedBuilder: (context, stage) => oneUiT != null
            ? _buildOneUiCard(context, oneUiT, track, state, player, stage)
            : appleT == null
            ? _buildMaterialCard(context, track, state, player, stage)
            : _buildAppleCard(context, appleT, track, state, player, stage),
      ),
    );
  }
}
