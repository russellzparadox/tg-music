import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../core/models/track.dart';
import '../../player/player_service.dart';
import '../../player/stereo_pan.dart';
import '../../state/cover_shape_provider.dart';
import '../../state/preview_swipe_provider.dart';
import '../../state/stereo_swipe_provider.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_route.dart';
import '../theme/expressive_shapes.dart';
import '../util/format.dart';
import '../util/group_navigation.dart';
import '../widgets/message_text.dart';
import '../widgets/swipe_previews.dart';
import '../widgets/track_swipe.dart';
import '../widgets/cover_art.dart';
import '../widgets/cover_shape_clip.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/expressive_play_button.dart';
import '../widgets/glass/liquid_glass.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/sleep_timer_button.dart';
import '../widgets/player_background.dart';
import '../widgets/playback_tuning_button.dart';
import '../widgets/player/apple_player.dart';
import '../widgets/transitions_sheet.dart';
import '../widgets/track_actions.dart';
import '../widgets/wavy_seek_bar.dart';
import '../screens/lyrics_screen.dart';

void openNowPlaying(BuildContext context) {
  // Drop focus first: otherwise closing this page hands focus back to the
  // song search field and the keyboard pops up.
  FocusManager.instance.primaryFocus?.unfocus();
  Navigator.of(context).push(
    ExpressiveRoute<void>(
      builder: (_) => const NowPlayingScreen(),
      opaque: false,
    ),
  );
}

/// Pushes Now Playing with no transition of its own, for the hand-off after a
/// swipe up from the mini player has already shown it fully open.
void openNowPlayingInstantly(BuildContext context) {
  FocusManager.instance.primaryFocus?.unfocus();
  Navigator.of(context).push(
    ExpressiveRoute<void>(
      builder: (_) => const NowPlayingScreen(),
      opaque: false,
      interactive: true,
    ),
  );
}

/// Upward drag distance that opens the queue (same as the mini player).
const double _swipeUpDistance = 48;

/// Most the page stretches upward (rubber band) before the queue opens.
const double _rubberLimit = 28;

/// A downward release past this fraction of the height dismisses the screen.
const double _dismissFraction = 0.25;

/// Or a fling faster than this (logical px per second) dismisses it.
const double _flingVelocity = 700;

/// Full player: big cover, seek bar, transport controls and favorite toggle.
///
/// Vertical gestures on the body: swipe up opens the queue, swipe down drags
/// the page away (and pops when released far or fast enough). The seek bar is
/// excluded so its slider drags stay its own.
class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key, this.reveal});

  /// Set while the page is being opened by a drag from the mini player (it
  /// then lives in an overlay, not a route): how many px of it are shown.
  final ValueListenable<double>? reveal;

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen>
    with SingleTickerProviderStateMixin {
  /// Slider position while the user drags; null when not dragging.
  double? _dragMs;

  /// Downward offset in px of the page while it is dragged away.
  late final AnimationController _dismissDrag = AnimationController.unbounded(
    vsync: this,
  );

  final GlobalKey _seekBarKey = GlobalKey();
  double _verticalTotal = 0;
  bool _gestureOnSeekBar = false;
  bool _dismissing = false;

  @override
  void dispose() {
    _dismissDrag.dispose();
    super.dispose();
  }

  bool _isOnSeekBar(Offset global) {
    final box = _seekBarKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(global);
  }

  void _onVerticalStart(DragStartDetails details) {
    _dismissDrag.stop();
    _verticalTotal = 0;
    _gestureOnSeekBar = _isOnSeekBar(details.globalPosition);
  }

  void _onVerticalUpdate(DragUpdateDetails details) {
    if (_gestureOnSeekBar || _dismissing) return;
    _verticalTotal += details.delta.dy;
    // Downward movement drags the page away 1:1. Upward is for the queue: the
    // page only stretches a little, with growing resistance (rubber band).
    final cur = _dismissDrag.value;
    final dy = details.delta.dy;
    if (cur + dy >= 0) {
      _dismissDrag.value = cur + dy;
    } else {
      final room = 1 - (-cur / _rubberLimit).clamp(0.0, 1.0);
      final pull = (cur < 0 ? dy : cur + dy) * 0.35 * room;
      _dismissDrag.value = (cur < 0 ? cur + pull : pull).clamp(
        -_rubberLimit,
        0.0,
      );
    }
  }

  void _onVerticalEnd(DragEndDetails details) {
    if (_gestureOnSeekBar || _dismissing) return;
    final vy = details.primaryVelocity ?? 0;
    if (_verticalTotal < -_swipeUpDistance || vy < -_flingVelocity) {
      _springBack(0);
      showQueueSheet(context);
      return;
    }
    final height = MediaQuery.sizeOf(context).height;
    final far = _dismissDrag.value >= height * _dismissFraction;
    if (far || vy > _flingVelocity) {
      _dismiss(height, vy);
    } else {
      _springBack(vy);
    }
  }

  void _springBack(double velocity) {
    _dismissDrag.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: 420,
          ratio: 0.75,
        ),
        _dismissDrag.value,
        0,
        velocity,
      ),
    );
  }

  Future<void> _dismiss(double height, double velocity) async {
    _dismissing = true;
    final navigator = Navigator.of(context);
    if (!reduceMotion(context)) {
      // Keep the finger's speed: the page carries on at the release velocity
      // (at least a brisk minimum) until it leaves the screen.
      final remaining = height - _dismissDrag.value;
      final speed = velocity > 1200 ? velocity : 1200.0;
      await _dismissDrag.animateTo(
        height,
        duration: Duration(
          milliseconds: (remaining / speed * 1000).clamp(80, 260).round(),
        ),
        curve: Curves.linear,
      );
    }
    navigator.maybePop();
  }

  /// Opens lyrics for the song that is playing now. The lyrics page follows
  /// the player from then on, so it needs no fixed track.
  void _openLyrics(Track track) {
    Navigator.of(
      context,
    ).push(ExpressiveRoute<void>(builder: (_) => LyricsScreen(track: track)));
  }

  // ---- Apple style artwork transition bookkeeping ----

  /// Track the artwork currently shows, and the direction its last change
  /// travelled (1 = next, -1 = previous).
  String? _artId;
  int? _artIndex;
  int _artDir = 1;
  bool _artAnimate = true;

  /// Direction hinted by the last next / previous press or swipe.
  int? _dirHint;

  /// When a swipe last committed: the swipe already slid the new artwork in,
  /// so the switcher must not animate it a second time.
  DateTime? _swipeAt;

  void _noteTrack(Track track, PlayerSnapshot state) {
    if (_artId == track.id) return;
    final idx = state.index;
    if (_artId != null) {
      _artDir =
          _dirHint ??
          ((idx != null && _artIndex != null && idx < _artIndex!) ? -1 : 1);
      _artAnimate =
          _swipeAt == null ||
          DateTime.now().difference(_swipeAt!) > const Duration(seconds: 2);
    }
    _dirHint = null;
    _artId = track.id;
    _artIndex = idx;
  }

  /// Apple Music style Now Playing: grabber, large artwork that springs down
  /// when paused, left-aligned title and artist with glass favourite / more
  /// buttons, a thin capsule scrubber, plain transport glyphs and a bottom row
  /// of glass buttons (lyrics, transitions, sleep timer, tuning, queue).
  Widget _applePage(
    BuildContext context, {
    required PlayerSnapshot state,
    required Track track,
    required PlayerService player,
  }) {
    final theme = Theme.of(context);
    final total = state.duration.inMilliseconds;
    final max = total > 0 ? total.toDouble() : 1.0;
    final position = (_dragMs ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, max);
    final reduce = reduceMotion(context);
    _noteTrack(track, state);
    final titleStyle = theme.textTheme.titleLarge?.copyWith(
      color: OnArt.primary,
      fontSize: 22,
      fontWeight: FontWeight.w600,
    );
    final artistStyle = theme.textTheme.titleLarge?.copyWith(
      color: OnArt.secondary,
      fontSize: 20,
      fontWeight: FontWeight.w400,
    );
    final onArtist = hasKnownArtist(track)
        ? () => openArtistOf(Navigator.of(context), track)
        : null;

    void skip(int dir, Future<void> Function() go) {
      _dirHint = dir;
      go();
    }

    Widget art() => AspectRatio(
      aspectRatio: 1,
      child: Hero(
        tag: 'cover-${track.id}',
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppleTokens.largeArtRadius),
            boxShadow: const [
              BoxShadow(
                color: Color(0x59000000),
                blurRadius: 40,
                offset: Offset(0, 20),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppleTokens.largeArtRadius),
            child: CoverArt(
              path: track.coverPath,
              trackId: track.id,
              precacheNext: true,
              radius: 0,
              icon: Icons.music_note,
            ),
          ),
        ),
      ),
    );

    return PlayerBackground(
      track: track,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              AppleGrabber(onTap: () => Navigator.of(context).maybePop()),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 8,
                    ),
                    // Spring down to 85 % when paused; back up with a little
                    // overshoot when playing, like iOS.
                    child: SpringScale(
                      key: const ValueKey('art-scale'),
                      scale: state.playing ? 1 : 0.85,
                      child: TrackSwipe(
                        contentKey: track.id,
                        nextPreview: state.nextTrack == null
                            ? null
                            : ArtworkNeighbor(track: state.nextTrack!),
                        previousPreview: state.previousTrack == null
                            ? null
                            : ArtworkNeighbor(track: state.previousTrack!),
                        onDragProgress: (dx) {
                          StereoPan.onDragProgress(dx);
                          player.swipePreviewUpdate(dx);
                        },
                        onSwipeCommit: (forward) {
                          _swipeAt = DateTime.now();
                          _dirHint = forward ? 1 : -1;
                          player.swipePreviewCommit();
                        },
                        onSettled: player.swipePreviewEnd,
                        onNext: () => player.next(),
                        onPrevious: () => player.previous(),
                        // Next / previous from the buttons or auto-advance:
                        // the artwork slides and cross-fades in the direction
                        // of travel.
                        child: DirectionalSwitcher(
                          contentKey: track.id,
                          direction: _artDir,
                          animate: _artAnimate,
                          child: art(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          // Title and artist cross-fade (with a small rise) to
                          // the next song's; long titles glide sideways.
                          child: AnimatedSwitcher(
                            duration: reduce
                                ? Duration.zero
                                : const Duration(milliseconds: 380),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeIn,
                            layoutBuilder: (current, previous) => Stack(
                              alignment: Alignment.centerLeft,
                              children: [...previous, ?current],
                            ),
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: Offset(0.06 * _artDir, 0),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: Column(
                              key: ValueKey(track.id),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppleMarquee(
                                  text: track.title,
                                  style: titleStyle,
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: onArtist,
                                  child: AppleMarquee(
                                    text: track.artist,
                                    style: artistStyle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        AppleCircleButton(
                          tooltip: track.favorite
                              ? 'Remove from favorites'
                              : 'Add to favorites',
                          icon: track.favorite
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          selected: track.favorite,
                          onPressed: () => ref
                              .read(repositoryProvider)
                              .setFavorite(track.id, !track.favorite),
                        ),
                        AppleCircleButton(
                          tooltip: 'More',
                          icon: Icons.more_horiz_rounded,
                          onPressed: () => showTrackActions(
                            context,
                            ref,
                            track,
                            onArt: true,
                          ),
                        ),
                      ],
                    ),
                    // Quiet message text card; nothing until there is text.
                    AnimatedSize(
                      duration: reduce
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      alignment: Alignment.topCenter,
                      child: MessageTextCard(track: track),
                    ),
                    // Download status or error. Collapses when idle.
                    AnimatedSize(
                      duration: reduce
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      alignment: Alignment.topCenter,
                      child: _LoadStatus(
                        trackId: track.id,
                        isDownloaded: track.isDownloaded,
                        buffering: state.buffering,
                        error: state.lastError,
                        onRetry: state.index == null
                            ? null
                            : () => player.skipTo(state.index!),
                      ),
                    ),
                    const SizedBox(height: 8),
                    KeyedSubtree(
                      key: _seekBarKey,
                      child: AppleScrubber(
                        position: position,
                        total: state.duration,
                        playing: state.playing && !state.buffering,
                        onChanged: total > 0
                            ? (v) => setState(() => _dragMs = v)
                            : null,
                        onChangeEnd: total > 0
                            ? (v) {
                                setState(() => _dragMs = null);
                                player.seek(Duration(milliseconds: v.round()));
                              }
                            : null,
                        onSeekBy: (delta) => player.seek(
                          Duration(
                            milliseconds: (position + delta.inMilliseconds)
                                .clamp(0, max)
                                .round(),
                          ),
                        ),
                        center: AppleScrubberLabel(
                          mixing: state.mixing,
                          format: formatBadge(track.fileName),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    AppleTransport(
                      playing: state.playing,
                      loading: state.buffering,
                      onPrevious: () => skip(-1, player.previous),
                      onPlayPause: () => player.togglePlay(),
                      onNext: () => skip(1, player.next),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Center(
                            child: AppleGlassButton(
                              icon: Icons.format_quote_rounded,
                              tooltip: 'Lyrics',
                              onPressed: () => _openLyrics(track),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: AppleGlassButton(
                              icon: Icons.auto_awesome_rounded,
                              tooltip: 'Song transitions',
                              onPressed: () => showTransitionsSheet(context),
                            ),
                          ),
                        ),
                        const SleepTimerButton(),
                        const Expanded(
                          child: Center(child: PlaybackTuningButton()),
                        ),
                        Expanded(
                          child: Center(
                            child: AppleGlassButton(
                              icon: Icons.queue_music_rounded,
                              tooltip: 'Up next',
                              onPressed: () => showQueueSheet(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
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
    final current = state.current;
    final theme = Theme.of(context);

    if (current == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Nothing is playing')),
      );
    }

    final track = ref.watch(trackByIdProvider(current.id)).value ?? current;
    final player = ref.read(playerServiceProvider);
    precacheNeighborCover(context, state.nextTrack, 600);
    precacheNeighborCover(context, state.previousTrack, 600);
    final total = state.duration.inMilliseconds;
    final max = total > 0 ? total.toDouble() : 1.0;
    final position = (_dragMs ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, max);
    // The snapshot does not expose shuffle order, so only name the next track
    // when play order matches queue order.
    final next =
        (!state.shuffle &&
            state.index != null &&
            state.index! + 1 < state.queue.length)
        ? state.queue[state.index! + 1]
        : null;

    final Widget page = context.isApple
        ? _applePage(context, state: state, track: track, player: player)
        : PlayerBackground(
            track: track,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              appBar: AppBar(
                title: const Text('Now playing'),
                centerTitle: true,
                backgroundColor: Colors.transparent,
                leading: IconButton.filledTonal(
                  tooltip: 'Back',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                actions: const [
                  SizedBox(width: 56, child: PlaybackTuningButton()),
                ],
              ),
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      Expanded(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: TrackSwipe(
                              contentKey: track.id,
                              nextPreview: state.nextTrack == null
                                  ? null
                                  : ArtworkNeighbor(track: state.nextTrack!),
                              previousPreview: state.previousTrack == null
                                  ? null
                                  : ArtworkNeighbor(
                                      track: state.previousTrack!,
                                    ),
                              onDragProgress: (dx) {
                                StereoPan.onDragProgress(dx);
                                player.swipePreviewUpdate(dx);
                              },
                              onSwipeCommit: (_) => player.swipePreviewCommit(),
                              onSettled: player.swipePreviewEnd,
                              onNext: () => player.next(),
                              onPrevious: () => player.previous(),
                              child: AspectRatio(
                                aspectRatio: 1,
                                child: Hero(
                                  tag: 'cover-${track.id}',
                                  flightShuttleBuilder:
                                      (ctx, anim, dir, from, to) {
                                        final t = CurvedAnimation(
                                          parent:
                                              dir == HeroFlightDirection.push
                                              ? anim
                                              : ReverseAnimation(anim),
                                          curve:
                                              ExpressiveMotion.effectsDefault,
                                        );
                                        return ClipPath(
                                          clipper: MorphClipper(
                                            // Mini player and Now Playing share the
                                            // cover shape setting, so the hero keeps it.
                                            Morph(
                                              ref
                                                  .read(coverShapeProvider)
                                                  .polygon,
                                              ref
                                                  .read(coverShapeProvider)
                                                  .polygon,
                                            ),
                                            t,
                                          ),
                                          child: to.widget is Hero
                                              ? (to.widget as Hero).child
                                              : const SizedBox.shrink(),
                                        );
                                      },
                                  child: CoverShapeClip(
                                    child: CoverArt(
                                      path: track.coverPath,
                                      trackId: track.id,
                                      precacheNext: true,
                                      radius: 0,
                                      icon: Icons.music_note,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      _TrackInfo(
                        track: track,
                        onToggleFavorite: () {
                          ref
                              .read(repositoryProvider)
                              .setFavorite(track.id, !track.favorite);
                        },
                        onMore: () => showTrackActions(context, ref, track),
                        onArtist: hasKnownArtist(track)
                            ? () => openArtistOf(Navigator.of(context), track)
                            : null,
                        onAlbum: hasKnownAlbum(track)
                            ? () => openAlbumOf(Navigator.of(context), track)
                            : null,
                      ),
                      // Quiet message text card; nothing until there is text.
                      AnimatedSize(
                        duration: reduceMotion(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        alignment: Alignment.topCenter,
                        child: MessageTextCard(track: track),
                      ),
                      // Slot A: download status or error. Collapses to nothing when idle.
                      AnimatedSize(
                        duration: reduceMotion(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        alignment: Alignment.topCenter,
                        child: _LoadStatus(
                          trackId: track.id,
                          isDownloaded: track.isDownloaded,
                          buffering: state.buffering,
                          error: state.lastError,
                          onRetry: state.index == null
                              ? null
                              : () => player.skipTo(state.index!),
                        ),
                      ),
                      const SizedBox(height: 8),
                      KeyedSubtree(
                        key: _seekBarKey,
                        child: WavySeekBar(
                          value: position,
                          max: max,
                          playing: state.playing && !state.buffering,
                          onChanged: total > 0
                              ? (v) => setState(() => _dragMs = v)
                              : null,
                          onChangeEnd: total > 0
                              ? (v) {
                                  setState(() => _dragMs = null);
                                  player.seek(
                                    Duration(milliseconds: v.round()),
                                  );
                                }
                              : null,
                          semanticValue:
                              '${formatDuration(Duration(milliseconds: position.round()))} of ${formatDuration(state.duration)}',
                          semanticIncreasedValue:
                              '${formatDuration(Duration(milliseconds: (position + 10000).clamp(0.0, max).round()))} of ${formatDuration(state.duration)}',
                          semanticDecreasedValue:
                              '${formatDuration(Duration(milliseconds: (position - 10000).clamp(0.0, max).round()))} of ${formatDuration(state.duration)}',
                          onIncrease: total > 0
                              ? () => player.seek(
                                  Duration(
                                    milliseconds: (position + 10000)
                                        .clamp(0, max)
                                        .round(),
                                  ),
                                )
                              : null,
                          onDecrease: total > 0
                              ? () => player.seek(
                                  Duration(
                                    milliseconds: (position - 10000)
                                        .clamp(0, max)
                                        .round(),
                                  ),
                                )
                              : null,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              formatDuration(
                                Duration(milliseconds: position.round()),
                              ),
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFeatures: tabularFigures,
                              ),
                            ),
                            Text(
                              formatDuration(state.duration),
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFeatures: tabularFigures,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // connected button group: prev | play | next, 4 dp apart
                          _TransportButton(
                            tooltip: 'Previous',
                            icon: Icons.skip_previous_rounded,
                            onPressed: () => player.previous(),
                            radius: const BorderRadius.horizontal(
                              left: Radius.circular(40),
                              right: Radius.circular(12),
                            ),
                          ),
                          const SizedBox(width: 4),
                          ExpressivePlayButton(
                            size: 88,
                            playing: state.playing,
                            loading: state.buffering,
                            onPressed: () => player.togglePlay(),
                          ),
                          const SizedBox(width: 4),
                          _TransportButton(
                            tooltip: 'Next',
                            icon: Icons.skip_next_rounded,
                            onPressed: () => player.next(),
                            radius: const BorderRadius.horizontal(
                              left: Radius.circular(12),
                              right: Radius.circular(40),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Secondary row: shuffle, repeat, lyrics, sleep timer.
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _ModeButton(
                            tooltip: 'Shuffle',
                            active: state.shuffle,
                            icon: Icons.shuffle_rounded,
                            onPressed: () => player.setShuffle(!state.shuffle),
                          ),
                          _ModeButton(
                            tooltip: switch (state.repeat) {
                              RepeatMode.off => 'Repeat off',
                              RepeatMode.all => 'Repeat all',
                              RepeatMode.one => 'Repeat one',
                            },
                            active: state.repeat != RepeatMode.off,
                            icon: state.repeat == RepeatMode.one
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded,
                            onPressed: () => player.cycleRepeat(),
                          ),
                          IconButton(
                            tooltip: 'Lyrics',
                            iconSize: 24,
                            icon: const Icon(Icons.lyrics_outlined),
                            onPressed: () => _openLyrics(track),
                          ),
                          const SleepTimerButton(),
                        ],
                      ),
                      _MixChip(visible: state.mixing),
                      const SizedBox(height: 16),
                      FilledButton.tonalIcon(
                        onPressed: () => showQueueSheet(context),
                        icon: const Icon(Icons.queue_music_rounded),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: Text(
                            next == null
                                ? 'Up next'
                                : 'Up next · ${next.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
            ),
          );

    final reveal = widget.reveal;
    final height = MediaQuery.sizeOf(context).height;
    // Drag-to-dismiss: the whole page, app bar included, moves 1:1 with the
    // finger (no scaling, so the content stays exactly under the touch).
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _onVerticalStart,
      onVerticalDragUpdate: _onVerticalUpdate,
      onVerticalDragEnd: _onVerticalEnd,
      onVerticalDragCancel: () => _springBack(0),
      child: AnimatedBuilder(
        animation: reveal == null
            ? _dismissDrag
            : Listenable.merge([_dismissDrag, reveal]),
        child: page,
        builder: (context, child) {
          final r = reveal?.value;
          final hidden = r == null ? 0.0 : (height - r).clamp(0.0, height);
          final drag = _dismissDrag.value;
          Widget content = child!;
          if (context.isApple && drag > 0.5) {
            // Apple style: while it is pulled down, the page rounds its
            // corners and shrinks slightly (anchored at the top, so the part
            // under the finger barely moves), like an iOS sheet.
            final p = (drag / (height * 0.5)).clamp(0.0, 1.0);
            content = Transform.scale(
              scale: 1 - 0.05 * p,
              alignment: Alignment.topCenter,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  40 * (drag / 90).clamp(0.0, 1.0),
                ),
                child: content,
              ),
            );
          }
          final moved = Transform.translate(
            offset: Offset(0, drag + hidden),
            child: content,
          );
          if (r == null) return moved;
          // Opened by a drag: the scrim fades in with the reveal, and the
          // cover Hero stays off until the page is fully open (it would
          // otherwise fly from the mini player while the finger is moving).
          final progress = height > 0 ? (r / height).clamp(0.0, 1.0) : 1.0;
          return HeroMode(
            enabled: r >= height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.4 * progress),
                  ),
                ),
                moved,
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Slot A under the track info: download progress while buffering, or the
/// last playback error with a Retry button. Empty when there is nothing to say.
class _LoadStatus extends ConsumerWidget {
  const _LoadStatus({
    required this.trackId,
    required this.isDownloaded,
    required this.buffering,
    required this.error,
    required this.onRetry,
  });

  final String trackId;
  final bool isDownloaded;
  final bool buffering;
  final String? error;
  final VoidCallback? onRetry;

  static String _mb(int bytes) => (bytes / 1048576).toStringAsFixed(1);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Over the Apple art background: white on a translucent panel.
    final apple = context.isApple;
    final panel = apple ? OnArt.fill : scheme.errorContainer;
    final onPanel = apple ? OnArt.primary : scheme.onErrorContainer;
    final quiet = apple ? OnArt.secondary : scheme.onSurfaceVariant;
    final message = error;
    if (message != null) {
      final row = Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: onPanel),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: onPanel),
              ),
            ),
            if (onRetry != null)
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: onPanel,
                  minimumSize: const Size(64, 48),
                ),
                onPressed: onRetry,
                child: const Text('Retry'),
              ),
          ],
        ),
      );
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(
          liveRegion: true,
          container: true,
          child: apple
              // A Liquid Glass panel over the art background.
              ? LiquidGlass(
                  onArt: true,
                  blur: 16,
                  shadow: false,
                  radius: BorderRadius.circular(Corners.l),
                  child: Material(type: MaterialType.transparency, child: row),
                )
              : Material(
                  color: panel,
                  borderRadius: BorderRadius.circular(Corners.l),
                  child: row,
                ),
        ),
      );
    }
    if (!buffering) return const SizedBox(width: double.infinity);
    final progress = ref.watch(downloadForTrackProvider(trackId));
    final text = progress != null
        ? 'Downloading ${(progress.fraction * 100).round()}% · '
              '${_mb(progress.downloaded)} of ${_mb(progress.total)} MB'
        : isDownloaded
        ? 'Preparing…'
        : 'Downloading…';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ExpressiveLoader(size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: quiet,
                  fontFeatures: tabularFigures,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({
    required this.track,
    required this.onToggleFavorite,
    required this.onMore,
    this.onArtist,
    this.onAlbum,
  });

  final Track track;
  final VoidCallback onToggleFavorite;
  final VoidCallback onMore;

  /// Opens the artist / album page; null when unknown (not tappable).
  final VoidCallback? onArtist;
  final VoidCallback? onAlbum;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final favorite = track.favorite;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 4),
              _SubtitleLinks(
                track: track,
                onArtist: onArtist,
                onAlbum: onAlbum,
              ),
            ],
          ),
        ),
        IconButton.filledTonal(
          tooltip: favorite ? 'Remove from favorites' : 'Add to favorites',
          iconSize: 28,
          icon: Icon(
            favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          ),
          style: IconButton.styleFrom(
            backgroundColor: favorite ? scheme.errorContainer : null,
            foregroundColor: favorite ? scheme.onErrorContainer : null,
          ),
          onPressed: onToggleFavorite,
        ),
        IconButton(
          tooltip: 'More',
          icon: const Icon(Icons.more_vert),
          onPressed: onMore,
        ),
      ],
    );
  }
}

/// "Artist · Album" under the title. Each part is its own tap target with an
/// ink ripple when it leads somewhere; unknown parts are plain text.
class _SubtitleLinks extends StatelessWidget {
  const _SubtitleLinks({required this.track, this.onArtist, this.onAlbum});

  final Track track;
  final VoidCallback? onArtist;
  final VoidCallback? onAlbum;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.titleMedium?.copyWith(
      color: theme.colorScheme.primary,
    );
    // Same rule as trackSubtitle: no album when unknown or same as the title.
    final showAlbum =
        hasKnownAlbum(track) &&
        track.album.trim().toLowerCase() != track.title.trim().toLowerCase();

    Widget part(String text, VoidCallback? onTap, {required bool flex}) {
      final label = Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
      final child = onTap == null
          ? label
          : InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(Corners.s),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: label,
              ),
            );
      return flex ? Flexible(child: child) : child;
    }

    return Row(
      children: [
        part(track.artist, onArtist, flex: true),
        if (showAlbum) ...[
          Text(' · ', style: style),
          part(track.album.trim(), onAlbum, flex: true),
        ],
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.tooltip,
    required this.active,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final bool active;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      iconSize: 24,
      isSelected: active,
      icon: Icon(icon),
      selectedIcon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: active ? scheme.secondaryContainer : null,
        foregroundColor: active
            ? scheme.onSecondaryContainer
            : scheme.onSurfaceVariant,
      ),
      onPressed: onPressed,
    );
  }
}

class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    required this.radius,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 56,
      height: 72,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: scheme.secondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(icon, size: 32, color: scheme.onSecondaryContainer),
          ),
        ),
      ),
    );
  }
}

/// A small "AutoMix" pill that fades and grows in while two songs overlap and
/// folds away when the mix is over. It takes no space the rest of the time.
class _MixChip extends StatelessWidget {
  const _MixChip({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final pill = Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        label: 'AutoMix is blending into the next song',
        excludeSemantics: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.secondaryContainer.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 14,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 6),
                Text(
                  'AutoMix',
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: scheme.onSecondaryContainer),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return AnimatedSwitcher(
      duration: reduce ? Duration.zero : const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: visible
          ? KeyedSubtree(key: const ValueKey('automix-chip'), child: pill)
          : const SizedBox.shrink(key: ValueKey('no-automix-chip')),
    );
  }
}
