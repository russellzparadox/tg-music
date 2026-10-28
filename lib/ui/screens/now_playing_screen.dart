import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../ads/sponsored_card_view.dart';
import '../../core/models/track.dart';
import '../../player/player_service.dart';
import '../../player/stereo_pan.dart';
import '../../state/analysis_providers.dart';
import '../../state/cover_shape_provider.dart';
import '../../state/fade_providers.dart';
import '../../state/favorite_providers.dart';
import '../../state/preview_swipe_provider.dart';
import '../../state/stereo_swipe_provider.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_route.dart';
import '../theme/expressive_shapes.dart';
import '../theme/oneui_style.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../util/group_navigation.dart';
import '../widgets/message_text.dart';
import '../widgets/swipe_previews.dart';
import '../widgets/track_swipe.dart';
import '../widgets/cover_art.dart';
import '../widgets/cover_shape_clip.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/glass/liquid_glass.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/sleep_timer_button.dart';
import '../widgets/player_background.dart';
import '../widgets/playback_tuning_button.dart';
import '../widgets/player/apple_player.dart';
import '../widgets/player/beat_animation_setting.dart';
import '../widgets/player/beat_clock.dart';
import '../widgets/player/beat_effects.dart';
import '../widgets/transitions_sheet.dart';
import '../widgets/track_actions.dart';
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

  /// The last track shown, kept so the empty-queue fallback can keep the
  /// player's background for the frame before the page closes.
  Track? _lastTrack;

  /// The neighbour a skip just committed to. Until the player snapshot shows
  /// it as current (or [_pendingTimer] gives up), the title, artist, favourite,
  /// times and scrubber already show it, so they change with the artwork.
  Track? _pendingTrack;
  Timer? _pendingTimer;

  /// Intent the drag committed to when it passed touch slop: 1 = down
  /// (dismiss), -1 = up (queue), 0 = not decided yet. Held until release, so
  /// reversing mid-drag only cancels and never triggers the opposite action.
  int _lock = 0;

  @override
  void dispose() {
    _pendingTimer?.cancel();
    _dismissDrag.dispose();
    super.dispose();
  }

  /// Starts showing [next] (the neighbour a skip committed to) in the text.
  void _commitPending(Track next, bool forward) {
    _pendingTimer?.cancel();
    _artDir = forward ? 1 : -1;
    setState(() => _pendingTrack = next);
    _pendingTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() => _pendingTrack = null);
    });
  }

  /// The pending neighbour while the snapshot still shows another track; null
  /// once the snapshot's current track is the pending one (or after timeout).
  Track? _pendingFor(String currentId) {
    final pending = _pendingTrack;
    if (pending == null) return null;
    if (pending.id == currentId) {
      _pendingTrack = null;
      _pendingTimer?.cancel();
      _pendingTimer = null;
      return null;
    }
    return pending;
  }

  bool _isOnSeekBar(Offset global) {
    final box = _seekBarKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(global);
  }

  void _onVerticalStart(DragStartDetails details) {
    _dismissDrag.stop();
    _verticalTotal = 0;
    _lock = 0;
    _gestureOnSeekBar = _isOnSeekBar(details.globalPosition);
  }

  void _onVerticalUpdate(DragUpdateDetails details) {
    if (_gestureOnSeekBar || _dismissing) return;
    _verticalTotal += details.delta.dy;
    if (_lock == 0 && details.delta.dy != 0) {
      _lock = details.delta.dy > 0 ? 1 : -1;
    }
    // Downward movement drags the page away 1:1. Upward is for the queue: the
    // page only stretches a little, with growing resistance (rubber band).
    final cur = _dismissDrag.value;
    final dy = details.delta.dy;
    if (_lock > 0) {
      // Locked to dismissing: never stretches upward.
      _dismissDrag.value = (cur + dy).clamp(0.0, double.infinity);
    } else if (cur + dy >= 0) {
      // Locked to the queue: the page can return to rest, no further down.
      _dismissDrag.value = _lock < 0 ? 0.0 : cur + dy;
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
    final lock = _lock;
    _lock = 0;
    if (lock < 0 &&
        (_verticalTotal < -_swipeUpDistance || vy < -_flingVelocity) &&
        // Reversed back down at the end: that cancels, it does not open.
        vy < _flingVelocity) {
      HapticFeedback.selectionClick();
      _springBack(0);
      showQueueSheet(context);
      return;
    }
    final height = MediaQuery.sizeOf(context).height;
    final far = _dismissDrag.value >= height * _dismissFraction;
    if (lock > 0 && (far || vy > _flingVelocity)) {
      HapticFeedback.selectionClick();
      _dismiss(height, vy);
    } else {
      _springBack(vy);
    }
  }

  void _springBack(double velocity) {
    _dismissDrag
        .animateWith(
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
        )
        .catchError((Object _) {}); // cancelled by dispose
  }

  Future<void> _dismiss(double height, double velocity) async {
    _dismissing = true;
    final navigator = Navigator.of(context);
    if (!reduceMotion(context)) {
      // Keep the finger's speed: the page carries on at the release velocity
      // (at least a brisk minimum) until it leaves the screen.
      final remaining = height - _dismissDrag.value;
      final speed = velocity > 1200 ? velocity : 1200.0;
      await _dismissDrag
          .animateTo(
            height,
            duration: Duration(
              milliseconds: (remaining / speed * 1000).clamp(80, 260).round(),
            ),
            curve: Curves.linear,
          )
          .catchError((Object _) {}); // cancelled by dispose
    }
    navigator.maybePop();
  }

  /// Opens lyrics for the song that is playing now. The lyrics page follows
  /// the player from then on, so it needs no fixed track.
  void _openLyrics(Track track) {
    Navigator.of(context).push(lyricsRoute(track));
  }

  // ---- Artwork transition bookkeeping ----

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

  /// The track that swipe started from; the change away from it is the one
  /// the swipe already animated.
  String? _swipeFromId;

  void _noteTrack(Track track, PlayerSnapshot state) {
    if (_artId == track.id) return;
    final idx = state.index;
    if (_artId != null) {
      _artDir =
          _dirHint ??
          ((idx != null && _artIndex != null && idx < _artIndex!) ? -1 : 1);
      _artAnimate =
          _swipeAt == null ||
          _swipeFromId != _artId ||
          DateTime.now().difference(_swipeAt!) > const Duration(seconds: 2);
      _swipeFromId = null;
    }
    _dirHint = null;
    _artId = track.id;
    _artIndex = idx;
  }

  /// Now Playing, laid out like Apple Music in both styles: grabber, large
  /// artwork that springs down when paused, left-aligned title and artist
  /// with round favourite / more buttons, a scrubber with the times under it,
  /// centered transport controls and a bottom row of round buttons (lyrics,
  /// transitions, sleep timer, tuning, queue). Apple style draws glass and
  /// white-on-art; Material draws M3 surfaces, the expressive cover shape and
  /// the wavy seek bar.
  Widget _playerPage(
    BuildContext context, {
    required PlayerSnapshot state,
    required Track track,
    required PlayerService player,
  }) {
    final theme = Theme.of(context);
    final apple = context.isApple;
    // The text follows a committed swipe at once; the artwork and the snapshot
    // (the art's content key) keep their own timing.
    final pending = _pendingFor(track.id);
    final shown = pending ?? track;
    final isFav = isFavoriteNow(ref, shown);
    final ink = PlayerInk.of(context);
    final total = (pending?.duration ?? state.duration).inMilliseconds;
    final max = total > 0 ? total.toDouble() : 1.0;
    final position =
        (_dragMs ??
                (pending != null
                    ? 0.0
                    : state.position.inMilliseconds.toDouble()))
            .clamp(0.0, max);
    final reduce = reduceMotion(context);
    // Beat effect: the phrase energy at this position scales the Material
    // wavy bar's amplitude. Null while the effect is off or no analysis.
    final beatOn = ref.watch(beatEffectOnProvider);
    final beatAnalysis = beatOn
        ? ref.watch(beatAnalysisProvider(track.id)).value
        : null;
    final beatEnergy = beatAnalysis == null
        ? null
        : phraseEnergyAt(position.round(), beatAnalysis);
    _noteTrack(track, state);
    final titleStyle = theme.textTheme.titleLarge?.copyWith(
      color: ink.primary,
      fontSize: 22,
      fontWeight: apple ? FontWeight.w600 : null,
    );
    final artistStyle = theme.textTheme.titleLarge?.copyWith(
      color: ink.secondary,
      fontSize: 20,
      fontWeight: FontWeight.w400,
    );
    final onArtist = hasKnownArtist(shown)
        ? () => openArtistOf(Navigator.of(context), shown)
        : null;

    void skip(int dir, Future<void> Function() go) {
      _dirHint = dir;
      go();
    }

    Widget art() => AspectRatio(
      aspectRatio: 1,
      child: apple
          ? Hero(
              tag: 'cover-${track.id}',
              child: beatArtworkIfActive(
                active: beatOn,
                coverPath: track.coverPath,
                child: AppleArtworkFrame(
                  child: CoverArt(
                    path: track.coverPath,
                    trackId: track.id,
                    precacheNext: true,
                    radius: 0,
                    icon: Icons.music_note,
                  ),
                ),
              ),
            )
          // Material: the cover in the chosen expressive shape; the Hero
          // keeps that shape in flight.
          : Hero(
              tag: 'cover-${track.id}',
              flightShuttleBuilder: (ctx, anim, dir, from, to) {
                final t = CurvedAnimation(
                  parent: dir == HeroFlightDirection.push
                      ? anim
                      : ReverseAnimation(anim),
                  curve: ExpressiveMotion.effectsDefault,
                );
                final polygon = ref.read(coverShapeProvider).polygon;
                return ClipPath(
                  clipper: MorphClipper(Morph(polygon, polygon), t),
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
    );

    return PlayerBackground(
      track: shown,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              AppleGrabber(onTap: () => Navigator.of(context).maybePop()),
              Expanded(
                child: Stack(
                  children: [
                    Center(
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
                            springRelease: apple,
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
                              _swipeFromId = track.id;
                              _dirHint = forward ? 1 : -1;
                              final next = forward
                                  ? state.nextTrack
                                  : state.previousTrack;
                              if (next != null) _commitPending(next, forward);
                              player.swipePreviewCommit();
                            },
                            onSettled: player.swipePreviewEnd,
                            onNext: () => player.next(),
                            onPrevious: () => player.skipToPrevious(),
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
                    // Sponsored card: laid over the bottom of the artwork, so the
                    // title and controls below never move. Empty without a card.
                    Positioned(
                      left: 28,
                      right: 28,
                      top: 0,
                      bottom: 4,
                      // Align passes the height limit on and takes no touches
                      // where the card is not, so swipes on the art still work.
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: SponsoredSlot(trackId: shown.id),
                      ),
                    ),
                  ],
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
                          // the next song's; long titles glide sideways. After
                          // a swipe the artwork has already moved, so the text
                          // changes at once with only a short fade.
                          child: AnimatedSwitcher(
                            duration: reduce
                                ? Duration.zero
                                : Duration(
                                    milliseconds: pending == null && _artAnimate
                                        ? 380
                                        : 100,
                                  ),
                            // The outgoing text fades with the reverse
                            // duration of the entry it was created with, so
                            // it is pinned short for every change.
                            reverseDuration: reduce
                                ? Duration.zero
                                : const Duration(milliseconds: 100),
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
                              key: ValueKey(shown.id),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppleMarquee(
                                  text: shown.title,
                                  style: titleStyle,
                                ),
                                if (apple)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: onArtist,
                                    child: AppleMarquee(
                                      text: shown.artist,
                                      style: artistStyle,
                                    ),
                                  )
                                else
                                  // Artist and album are each a tap target.
                                  _SubtitleLinks(
                                    track: shown,
                                    onArtist: onArtist,
                                    onAlbum: hasKnownAlbum(shown)
                                        ? () => openAlbumOf(
                                            Navigator.of(context),
                                            shown,
                                          )
                                        : null,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        AppleCircleButton(
                          tooltip: isFav
                              ? 'Remove from favorites'
                              : 'Add to favorites',
                          icon: apple
                              ? (isFav
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded)
                              : (isFav
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded),
                          selected: isFav,
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.maybeOf(
                              context,
                            );
                            final err = await toggleFavoriteWidget(ref, shown);
                            if (err != null) {
                              messenger?.showSnackBar(
                                SnackBar(content: Text(friendlyError(err))),
                              );
                            }
                          },
                        ),
                        AppleCircleButton(
                          tooltip: 'More',
                          icon: apple
                              ? Icons.more_horiz_rounded
                              : Icons.more_vert,
                          onPressed: () => showTrackActions(
                            context,
                            ref,
                            shown,
                            onArt: true,
                          ),
                        ),
                      ],
                    ),
                    // One slot for both the quiet message text card (nothing
                    // until there is text) and the download status or error:
                    // the status takes the card's place while buffering or
                    // failed, so nothing below ever moves.
                    _MessageOrStatusSlot(
                      track: shown,
                      showStatus: state.buffering || state.lastError != null,
                      status: _LoadStatus(
                        trackId: shown.id,
                        isDownloaded: shown.isDownloaded,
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
                        energy: beatEnergy,
                        total: pending != null
                            ? pending.duration
                            : state.duration,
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
                          format: formatBadge(shown.fileName),
                        ),
                      ),
                    ),
                    SizedBox(height: apple ? 4 : 12),
                    AppleTransport(
                      playing: state.playing,
                      loading: state.buffering,
                      onPrevious: () => skip(-1, player.previous),
                      onPlayPause: () => player.togglePlay(),
                      onNext: () => skip(1, player.next),
                    ),
                    SizedBox(height: apple ? 4 : 12),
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
                              selected:
                                  (ref.watch(fadeLengthProvider).value ??
                                      FadePrefs.current) !=
                                  FadeLength.off,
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
                    const SizedBox(height: 16),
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

    // The queue emptied while this page is open (the last song was removed):
    // there is nothing left to show, so close it.
    ref.listen(playerStateProvider.select((s) => s.current == null), (
      _,
      empty,
    ) {
      if (empty && mounted) Navigator.of(context).maybePop();
    });

    if (current == null) {
      // Only seen for a frame before the page closes: keep the player's look
      // on the last track's background, with the grabber to close it.
      final last = _lastTrack;
      final onArt = context.isApple || context.isOneUi;
      final page = Scaffold(
        backgroundColor: last != null
            ? Colors.transparent
            : (onArt ? Colors.black : null),
        body: SafeArea(
          child: Column(
            children: [
              AppleGrabber(onTap: () => Navigator.of(context).maybePop()),
              Expanded(
                child: Center(
                  child: Text(
                    'Nothing is playing',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: PlayerInk.of(context).secondary),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      return last == null ? page : PlayerBackground(track: last, child: page);
    }

    final track = ref.watch(trackByIdProvider(current.id)).value ?? current;
    _lastTrack = track;
    final player = ref.read(playerServiceProvider);
    precacheNeighborCover(context, state.nextTrack, 600);
    precacheNeighborCover(context, state.previousTrack, 600);

    // Beat clock over the whole page: it only publishes a frame for the beat
    // visuals inside (no layout, no gestures).
    final beatOn = ref.watch(beatEffectOnProvider);
    final Widget page = BeatClock(
      positionMs: state.position.inMilliseconds,
      playing: state.playing && !state.buffering,
      analysis: beatOn ? ref.watch(beatAnalysisProvider(track.id)).value : null,
      active: beatOn,
      reduceMotion: reduceMotion(context),
      child: _playerPage(context, state: state, track: track, player: player),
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
      onVerticalDragCancel: () {
        _lock = 0;
        _springBack(0);
      },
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
    // One UI is a dark player too: white on a translucent panel.
    final onArt = apple || context.isOneUi;
    final panel = onArt ? OnArt.fill : scheme.errorContainer;
    final onPanel = onArt ? OnArt.primary : scheme.onErrorContainer;
    final quiet = onArt ? OnArt.secondary : scheme.onSurfaceVariant;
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
    final progress = buffering
        ? ref.watch(downloadForTrackProvider(trackId))
        : null;
    final text = progress != null
        ? 'Downloading ${(progress.fraction * 100).round()}% · '
              '${_mb(progress.downloaded)} of ${_mb(progress.total)} MB'
        : isDownloaded
        ? 'Preparing…'
        : 'Downloading…';
    // Always laid out at a fixed height; only its opacity changes.
    // Same slot as the message text card: no padding of its own.
    return SizedBox(
      key: const ValueKey('load-status-slot'),
      height: kMessageTextSlotHeight,
      width: double.infinity,
      child: ExcludeSemantics(
        excluding: !buffering,
        // The loader only exists while buffering (it animates forever).
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          layoutBuilder: (current, previous) => Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [...previous, ?current],
          ),
          child: !buffering
              ? const SizedBox.expand(key: ValueKey('idle'))
              : Align(
                  key: const ValueKey('busy'),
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
        ),
      ),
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
    // Apple and One UI draw this player dark whatever the app brightness, so
    // the light-theme accent would not have the contrast; Material keeps it.
    final style = theme.textTheme.titleMedium?.copyWith(
      color: context.isApple || context.isOneUi
          ? OnArt.secondary
          : theme.colorScheme.primary,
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

/// The one slot under the track info: the message text card normally, the
/// download status or error while [showStatus]. The card stays laid out
/// (hidden) so the slot never changes height between the two.
class _MessageOrStatusSlot extends StatelessWidget {
  const _MessageOrStatusSlot({
    required this.track,
    required this.showStatus,
    required this.status,
  });

  final Track track;
  final bool showStatus;
  final Widget status;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Visibility(
          visible: !showStatus,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: MessageTextCard(track: track),
        ),
        if (showStatus) status,
      ],
    );
  }
}
