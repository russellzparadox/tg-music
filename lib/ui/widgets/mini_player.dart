import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../player/player_service.dart' show PlayerService, PlayerSnapshot;
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../screens/now_playing_screen.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';
import 'apple_list.dart';
import 'cover_art.dart';
import 'cover_shape_clip.dart';
import 'expressive_play_button.dart';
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
  const MiniPlayer({super.key});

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

  void _onVerticalStart() {
    if (_opening) return;
    _dragging = true;
    _gen++;
    _anim.stop();
    _base = _entry != null ? _anim.value : 0;
  }

  void _onVerticalUpdate(double total) {
    if (!_dragging) return;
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
      await _anim.animateTo(
        height,
        duration: Duration(
          milliseconds: (remaining / speed * 1000).clamp(80, 260).round(),
        ),
        curve: Curves.linear,
      );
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
      await _anim.animateWith(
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
      );
    }
    if (gen != _gen || !mounted) return;
    _anim.value = 0;
    _anim.stop();
    _removeEntry();
  }

  /// Apple Music pill: blurred translucent material, 48 cover with a 6
  /// radius, 15 medium title over a 13 secondary artist, plain play/pause and
  /// next glyphs and no progress bar. Tapping opens Now Playing.
  Widget _buildAppleCard(
    BuildContext context,
    AppleTokens t,
    Track track,
    PlayerSnapshot state,
    PlayerService player,
  ) {
    final theme = Theme.of(context);
    return AppleBlur(
      radius: BorderRadius.circular(16),
      border: true,
      shadow: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          excludeFromSemantics: true,
          onTap: () => openNowPlaying(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    button: true,
                    label:
                        'Now playing: ${track.title}, ${track.artist}. Open player',
                    onTap: () => openNowPlaying(context),
                    excludeSemantics: true,
                    child: Row(
                      children: [
                        Hero(
                          tag: 'cover-${track.id}',
                          child: CoverArt(
                            path: track.coverPath,
                            trackId: track.id,
                            precacheNext: true,
                            size: 48,
                            radius: AppleTokens.artRadius,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: state.playing ? 'Pause' : 'Play',
                  color: t.label,
                  iconSize: 30,
                  icon: state.buffering
                      ? SizedBox.square(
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
                        ),
                  onPressed: () => player.togglePlay(),
                ),
                IconButton(
                  tooltip: 'Next',
                  color: t.label,
                  iconSize: 30,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: () => player.next(),
                ),
              ],
            ),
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

    final theme = Theme.of(context);
    final player = ref.read(playerServiceProvider);
    final total = state.duration.inMilliseconds;
    final progress = total == 0
        ? null
        : (state.position.inMilliseconds / total).clamp(0.0, 1.0);

    final scheme = theme.colorScheme;
    // Neighbours in play order, for the swipe preview.
    final next = state.nextTrack;
    final previous = state.previousTrack;
    final coverPx = (48 * MediaQuery.devicePixelRatioOf(context)).round();
    precacheNeighborCover(context, next, coverPx);
    precacheNeighborCover(context, previous, coverPx);
    final appleT = context.apple;
    final card = appleT != null
        ? _buildAppleCard(context, appleT, track, state, player)
        : Material(
            color: scheme.primaryContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Corners.xl),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              excludeFromSemantics: true,
              onTap: () => openNowPlaying(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                    child: Row(
                      children: [
                        // One node for the cover and text: "Now playing: X, Y. Open player".
                        Expanded(
                          child: Semantics(
                            button: true,
                            label:
                                'Now playing: ${track.title}, ${track.artist}. Open player',
                            onTap: () => openNowPlaying(context),
                            excludeSemantics: true,
                            child: Row(
                              children: [
                                Hero(
                                  tag: 'cover-${track.id}',
                                  child: CoverShapeClip(
                                    child: CoverArt(
                                      path: track.coverPath,
                                      trackId: track.id,
                                      precacheNext: true,
                                      size: 48,
                                      radius: 0,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        track.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              color: scheme.onPrimaryContainer,
                                            ),
                                      ),
                                      Text(
                                        track.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.onPrimaryContainer
                                                  .withValues(alpha: 0.75),
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        ExpressivePlayButton(
                          size: 48,
                          playing: state.playing,
                          loading: state.buffering,
                          onPressed: () => player.togglePlay(),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Next',
                          color: scheme.onPrimaryContainer,
                          icon: const Icon(Icons.skip_next_rounded),
                          onPressed: () => player.next(),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: ExcludeSemantics(
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(2),
                        backgroundColor: scheme.onPrimaryContainer.withValues(
                          alpha: 0.2,
                        ),
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: TrackSwipe(
        contentKey: track.id,
        nextPreview: next == null ? null : MiniPlayerNeighbor(track: next),
        previousPreview: previous == null
            ? null
            : MiniPlayerNeighbor(track: previous),
        onDragProgress: (dx) {
          StereoPan.onDragProgress(dx);
          player.swipePreviewUpdate(dx);
        },
        onSwipeCommit: (_) => player.swipePreviewCommit(),
        onSettled: player.swipePreviewEnd,
        onNext: () => player.next(),
        onPrevious: () => player.previous(),
        onVerticalDragStart: _onVerticalStart,
        onVerticalDragUpdate: _onVerticalUpdate,
        onVerticalDragEnd: _onVerticalEnd,
        onVerticalDragCancel: _onVerticalCancel,
        child: card,
      ),
    );
  }
}
