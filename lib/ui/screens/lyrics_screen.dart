import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderBox, ScrollDirection;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../data/lyrics_dao.dart';
import '../../lyrics/lrc_parser.dart';
import '../../lyrics/lyrics_provider.dart';
import '../../lyrics/lyrics_service.dart';
import '../../lyrics/romanize.dart';
import '../../platform/keep_screen_on.dart';
import '../../share/share_card.dart' show maxShareLyricLines;
import '../../share/share_sheet.dart';
import '../../player/player_service.dart';
import '../../state/lyrics_providers.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_route.dart';
import '../theme/oneui_style.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/cover_art.dart';
import '../widgets/glass/effects_scope.dart';
import '../widgets/player/apple_player.dart';
import '../widgets/player/beat_effects.dart';
import '../widgets/player_background.dart';
import '../widgets/sheet_dismiss.dart';

/// The route every push of [LyricsScreen] uses. It is not opaque, so the page
/// underneath (Now Playing, a list, ...) stays painted while this page is
/// dragged away: the gap around the shrinking page shows that page, not black.
/// The [Listener] absorbs touches that land on the lyrics page itself, so
/// they do not fall through to the page beneath.
ExpressiveRoute<void> lyricsRoute(Track track) => ExpressiveRoute<void>(
  opaque: false,
  builder: (_) => Listener(
    behavior: HitTestBehavior.opaque,
    child: LyricsScreen(track: track),
  ),
);

/// Colours for the lyrics body: white at the usual opacities over the Apple
/// art background, the theme roles over the Material player background.
class _Ink {
  const _Ink({
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.panel,
    required this.onPanel,
  });

  factory _Ink.of(BuildContext context) {
    final ink = PlayerInk.of(context);
    // Apple and One UI players are dark art pages: white ink on a translucent
    // panel.
    if (context.isApple || context.isOneUi) {
      return _Ink(
        primary: ink.primary,
        secondary: ink.secondary,
        tertiary: ink.tertiary,
        panel: OnArt.fill,
        onPanel: OnArt.primary,
      );
    }
    final cs = Theme.of(context).colorScheme;
    return _Ink(
      primary: ink.primary,
      secondary: ink.secondary,
      tertiary: ink.tertiary,
      panel: cs.errorContainer,
      onPanel: cs.onErrorContainer,
    );
  }

  final Color primary;
  final Color secondary;
  final Color tertiary;

  /// Error panel background and its foreground.
  final Color panel;
  final Color onPanel;
}

/// Full-screen lyrics (feature E). Follows the player: it always shows the
/// song that is playing now and switches by itself when playback moves on
/// (next / previous, AutoMix, a tap in the queue). [track] is only used when
/// nothing is playing, and for a song opened from its own menu while another
/// one plays: that song stays until playback changes.
///
/// The transport at the bottom drives the real player, never a fixed track.
class LyricsScreen extends ConsumerStatefulWidget {
  const LyricsScreen({super.key, required this.track});

  final Track track;

  @override
  ConsumerState<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends ConsumerState<LyricsScreen>
    with SingleTickerProviderStateMixin {
  /// Apple style drag-to-dismiss: downward offset in px of the page.
  late final AnimationController _dismissDrag = AnimationController.unbounded(
    vsync: this,
  );
  bool _dismissing = false;
  final Stopwatch _dragClock = Stopwatch();
  double _dragVelocity = 0;

  /// A release past this fraction of the height dismisses, or a faster fling.
  static const double _dismissFraction = 0.25;
  static const double _flingVelocity = 700;

  /// Keep-awake state: the screen stays on only while this page is the top
  /// route, the player is playing and the app is in the foreground.
  final KeepScreenOn _keepOn = KeepScreenOn();
  // The window flag starts off, so nothing is sent until the state wants on.
  bool _keepOnSent = false;
  bool _playing = false;
  bool _appResumed = true;
  ModalRoute<dynamic>? _route;
  AppLifecycleListener? _lifecycle;

  @override
  void dispose() {
    _lifecycle?.dispose();
    _route?.animation?.removeStatusListener(_onRouteAnimation);
    _route?.secondaryAnimation?.removeStatusListener(_onRouteAnimation);
    _applyKeepOn(false);
    _dismissDrag.dispose();
    super.dispose();
  }

  void _dragStart() {
    if (_dismissing) return;
    _dismissDrag.stop();
    _dragVelocity = 0;
    _dragClock
      ..reset()
      ..start();
  }

  void _dragBy(double dy) {
    if (_dismissing) return;
    final us = _dragClock.elapsedMicroseconds;
    if (us > 0) {
      // Smoothed px/s from the last move.
      _dragVelocity = _dragVelocity * 0.4 + (dy / us * 1e6) * 0.6;
    }
    _dragClock
      ..reset()
      ..start();
    final cur = _dismissDrag.value;
    final next = cur + dy;
    // Downward follows the finger 1:1; above the rest position it resists.
    _dismissDrag.value = next >= 0 ? next : next * 0.2;
    if (_dismissDrag.value < -24) _dismissDrag.value = -24;
  }

  void _dragEnd(double velocity) {
    if (_dismissing) return;
    final height = MediaQuery.sizeOf(context).height;
    if (_dismissDrag.value >= height * _dismissFraction ||
        velocity > _flingVelocity) {
      _dismiss(height, velocity);
    } else {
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
  }

  Future<void> _dismiss(double height, double velocity) async {
    _dismissing = true;
    final navigator = Navigator.of(context);
    if (!reduceMotion(context)) {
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
    if (!mounted) return;
    final popped = await navigator.maybePop();
    if (!popped && mounted) {
      // Nothing to pop (or a guard refused): settle back in place.
      _dismissing = false;
      _dismissDrag.animateTo(0, duration: const Duration(milliseconds: 250));
    }
  }

  /// The lyrics list pulled down past its top edge drags the page too.
  bool _onListScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical || _dismissing) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _dragStart();
    } else if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0) {
      _dragBy(-n.overscroll);
    } else if (n is ScrollUpdateNotification &&
        n.dragDetails != null &&
        _dismissDrag.value > 0) {
      // Dragging back up: the page returns before the list scrolls on.
      _dragBy(-(n.scrollDelta ?? 0));
    } else if (n is ScrollEndNotification && _dismissDrag.value != 0) {
      _dragEnd(_dragVelocity);
    }
    return false;
  }

  /// The song shown. Recomputed on every build from the player.
  late Track _track = widget.track;

  /// True when opened for a song that is not the one playing (its menu in a
  /// list): that song stays until playback changes.
  late bool _pinned;

  /// Line selection for "Share lyrics": the indexes of the chosen lines, or
  /// null when not selecting. Entered by a long press on a line.
  Set<int>? _picked;

  /// Most lines one share card takes.
  static const int _maxPicked = maxShareLyricLines;

  /// The song playing when the screen opened, to tell when playback moves on.
  String? _openedWith;

  /// Set by "Try again" on the not-found state, so the next lookup for that
  /// song goes past the cache.
  String? _forceRefreshId;

  /// True while a provider picked from the source menu is being asked.
  bool _switching = false;

  LyricsRequest get _request =>
      (trackId: _track.id, forceRefresh: _forceRefreshId == _track.id);

  @override
  void initState() {
    super.initState();
    _evaluatePin();
    _playing = ref.read(playerStateProvider).playing;
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _appResumed = state == AppLifecycleState.resumed;
        _syncKeepOn();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.animation?.removeStatusListener(_onRouteAnimation);
      _route?.secondaryAnimation?.removeStatusListener(_onRouteAnimation);
      _route = route;
      route?.animation?.addStatusListener(_onRouteAnimation);
      route?.secondaryAnimation?.addStatusListener(_onRouteAnimation);
    }
    _syncKeepOn();
  }

  /// Push, pop and cover transitions of this page's route.
  void _onRouteAnimation(AnimationStatus _) => _syncKeepOn();

  /// True while this page is the top route and not being popped.
  bool get _onTop {
    final route = _route;
    if (route == null) return true;
    return route.isCurrent &&
        route.animation?.status != AnimationStatus.reverse;
  }

  void _syncKeepOn() => _applyKeepOn(_playing && _appResumed && _onTop);

  /// Sends only real changes to the native window flag.
  void _applyKeepOn(bool want) {
    if (want == _keepOnSent) return;
    _keepOnSent = want;
    _keepOn.setKeepOn(want);
  }

  @override
  void didUpdateWidget(LyricsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.id != widget.track.id) _evaluatePin();
  }

  void _evaluatePin() {
    final current = ref.read(playerStateProvider).current;
    _openedWith = current?.id;
    _pinned = current != null && current.id != widget.track.id;
  }

  void _retry() => ref.invalidate(lyricsProvider(_request));

  void _tryAgain() {
    ref.invalidate(lyricsProvider(_request));
    setState(() => _forceRefreshId = _track.id);
  }

  @override
  Widget build(BuildContext context) {
    // Playback moved on from the pinned song (or reached it): follow the
    // player from here.
    ref.listen<String?>(playerStateProvider.select((s) => s.current?.id), (
      previous,
      next,
    ) {
      if (_pinned && (next != _openedWith || next == widget.track.id)) {
        setState(() => _pinned = false);
      }
      // A selection belongs to the song it was made on.
      if (_picked != null && next != previous) {
        setState(() => _picked = null);
      }
    });
    ref.listen<bool>(playerStateProvider.select((s) => s.playing), (
      previous,
      next,
    ) {
      _playing = next;
      _syncKeepOn();
    });
    final current = ref.watch(playerStateProvider.select((s) => s.current));
    _track = _pinned ? widget.track : (current ?? widget.track);

    final tt = Theme.of(context).textTheme;
    // Stored lyrics show at once. The lookup may need the network: while it
    // runs, or when it fails, the stored text stays on screen.
    final lookup = ref.watch(lyricsProvider(_request));
    final stored = ref.watch(lyricsLocalProvider(_request.trackId)).value;
    final lyrics = !lookup.hasValue && stored != null
        ? AsyncData<Lyrics?>(stored)
        : lookup;
    final shown = lyrics.value;
    final hasOptions = shown != null && !shown.instrumental;

    final body = lyrics.when(
      loading: () => const _Skeleton(),
      error: (error, _) => error is LyricsUnavailableException
          ? _ErrorPanel(
              message:
                  "Couldn't reach ${_namesList(error.tried)}. Check your connection, then try again.",
              onRetry: _retry,
            )
          : _ErrorPanel(message: friendlyError(error), onRetry: _retry),
      data: (value) => Column(
        children: [
          if (_switching) const LinearProgressIndicator(),
          Expanded(child: _content(value)),
          if (value != null && !value.instrumental)
            _SourceLabel(source: value.source, onTap: _pickSource),
        ],
      ),
    );

    void openOptions() => _showLyricsOptionsSheet(
      context,
      trackId: _track.id,
      synced: shown!.synced,
      hasArabic: _hasArabic(shown),
    );

    final ink = _Ink.of(context);
    // Back leaves the line selection first, then closes the page.
    final page = PopScope(
      canPop: _picked == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) setState(() => _picked = null);
      },
      child: BeatFromPlayer(
        child: BeatBackdrop(
          color: ink.primary,
          child: PlayerBackground(
            track: _track,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: SafeArea(
                child: Column(
                  children: [
                    // The grabber and the header drag the whole page down.
                    GestureDetector(
                      key: const ValueKey('lyrics-drag-header'),
                      behavior: HitTestBehavior.translucent,
                      onVerticalDragStart: (_) => _dragStart(),
                      onVerticalDragUpdate: (d) => _dragBy(d.delta.dy),
                      onVerticalDragEnd: (d) =>
                          _dragEnd(d.primaryVelocity ?? _dragVelocity),
                      onVerticalDragCancel: () => _dragEnd(0),
                      child: Column(
                        children: [
                          AppleGrabber(
                            onTap: () => Navigator.of(context).maybePop(),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(
                                      AppleTokens.artRadius,
                                    ),
                                    child: CoverArt(
                                      path: _track.coverPath,
                                      size: 44,
                                      radius: 0,
                                      icon: Icons.music_note,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _track.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: tt.titleMedium?.copyWith(
                                          color: ink.primary,
                                        ),
                                      ),
                                      Text(
                                        _track.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: tt.bodyMedium?.copyWith(
                                          color: ink.secondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                // Always shown (disabled while loading) so the
                                // header does not jump when loading ends.
                                AppleCircleButton(
                                  icon: Icons.travel_explore_rounded,
                                  tooltip: 'Lyrics source',
                                  onPressed: lyrics.isLoading || _switching
                                      ? null
                                      : _pickSource,
                                ),
                                if (hasOptions)
                                  AppleCircleButton(
                                    icon: context.isApple
                                        ? Icons.more_horiz_rounded
                                        : Icons.more_vert,
                                    tooltip: 'Lyrics options',
                                    onPressed: openOptions,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _onListScroll,
                        child: body,
                      ),
                    ),
                    if (_picked != null)
                      _PickBar(
                        count: _picked!.length,
                        max: _maxPicked,
                        onCancel: _endPicking,
                        onShare: _picked!.isEmpty
                            ? null
                            : () => _shareLines(shown),
                      )
                    else
                      _TransportBar(track: _track),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _dismissDrag,
      child: page,
      builder: (context, child) {
        final drag = _dismissDrag.value;
        final height = MediaQuery.sizeOf(context).height;
        // Same widget structure at rest and while dragged, so the page's
        // state (and the gesture in flight) is never rebuilt from scratch.
        final t = (drag / (height * 0.5)).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(0, drag),
          child: Transform.scale(
            scale: 1 - 0.05 * t,
            alignment: Alignment.topCenter,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                40 * (drag / 90).clamp(0.0, 1.0),
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }

  /// "A", "A and B", "A, B and C"; LRCLIB when the list is empty.
  static String _namesList(List<String> names) {
    if (names.isEmpty) return 'LRCLIB';
    if (names.length == 1) return names.first;
    return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }

  Future<void> _pickSource() async {
    final current = ref.read(lyricsProvider(_request)).value?.source;
    final picked = await showAppSheet<String>(
      context: context,
      showDragHandle: !context.isApple,
      backgroundColor: context.isApple ? Colors.transparent : null,
      builder: (ctx) => ctx.isApple
          ? AppleGlassSheet(child: _SourceSheet(current: current))
          : _SourceSheet(current: current),
    );
    if (picked == null || !mounted) return;
    final info = LyricsProviderInfo.byId(picked);
    final name = info?.name ?? picked;
    final messenger = ScaffoldMessenger.of(context);
    final track = _track;
    setState(() => _switching = true);
    try {
      final found = await ref
          .read(lyricsServiceProvider)
          .fetchFrom(track, picked);
      if (!mounted || track.id != _track.id) return;
      if (found == null) {
        messenger.showSnackBar(
          SnackBar(content: Text('$name has no lyrics for this song')),
        );
      } else {
        final old = _request;
        setState(() => _forceRefreshId = null);
        ref.invalidate(lyricsProvider(old));
        ref.invalidate(lyricsProvider(_request));
      }
    } on LyricsUnavailableException {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text("Couldn't reach $name. Try again later.")),
      );
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  static bool _hasArabic(Lyrics value) =>
      value.lines.any((l) => hasArabicScript(l.text)) ||
      hasArabicScript(value.plain ?? '');

  Widget _content(Lyrics? value) {
    if (value == null) return _Empty(onTryAgain: _tryAgain);
    if (value.instrumental) return const _Instrumental();
    if (value.synced) {
      return _SyncedLyrics(
        key: ValueKey(_track.id),
        trackId: _track.id,
        lines: value.lines,
        picked: _picked,
        onLongPress: _startPicking,
        onPicked: _togglePicked,
      );
    }
    return _PlainLyrics(text: value.plain ?? '');
  }

  /// A long press on a line starts the selection with that line in it.
  void _startPicking(int index) {
    HapticFeedback.selectionClick();
    setState(() => _picked = {index});
  }

  void _endPicking() {
    if (_picked != null) setState(() => _picked = null);
  }

  void _togglePicked(int index) {
    final picked = _picked;
    if (picked == null) return;
    if (picked.contains(index)) {
      setState(() => picked.remove(index));
      return;
    }
    if (picked.length >= _maxPicked) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Up to $_maxPicked lines'),
        ),
      );
      return;
    }
    setState(() => picked.add(index));
  }

  /// The chosen lines' text in song order, for the share card.
  List<String> _pickedTexts(Lyrics? value) {
    final picked = _picked;
    if (picked == null || value == null || !value.synced) return const [];
    final indexes = picked.toList()..sort();
    return [
      for (final i in indexes)
        if (i < value.lines.length) value.lines[i].text,
    ];
  }

  Future<void> _shareLines(Lyrics? value) async {
    final lines = _pickedTexts(value);
    if (lines.isEmpty) return;
    await showShareSheet(context, ref, _track, lyricLines: lines);
    if (mounted) _endPicking();
  }
}

/// The bottom bar while lines are being picked: how many, Cancel, and
/// "Share lyrics" (disabled until a line is picked).
class _PickBar extends StatelessWidget {
  const _PickBar({
    required this.count,
    required this.max,
    required this.onCancel,
    required this.onShare,
  });

  final int count;
  final int max;
  final VoidCallback onCancel;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink.of(context);
    final tt = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$count of $max lines',
                    style: tt.bodyLarge?.copyWith(color: ink.secondary),
                  ),
                ),
                TextButton(
                  onPressed: onCancel,
                  child: Text(
                    'Cancel',
                    style: tt.titleMedium?.copyWith(color: ink.secondary),
                  ),
                ),
              ],
            ),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onShare,
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Share lyrics'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Lyrics from NetEase", under the lyrics; tapping opens the source menu.
class _SourceLabel extends StatelessWidget {
  const _SourceLabel({required this.source, required this.onTap});

  final String source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink.of(context);
    final tt = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        // A 48 dp touch target, the label centred in it.
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    'Lyrics from ${LyricsProviderInfo.labelFor(source)}',
                    style: tt.labelMedium?.copyWith(color: ink.secondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  size: 18,
                  color: ink.secondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lists every provider; picking one fetches this song from it.
class _SourceSheet extends StatelessWidget {
  const _SourceSheet({required this.current});

  final String? current;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    if (context.isApple) {
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Text('Lyrics source', style: tt.headlineSmall),
              ),
              AppleGroup(
                children: [
                  for (final p in LyricsProviderInfo.all)
                    AppleCheckRow(
                      title: p.name,
                      subtitle: p.synced
                          ? 'Synced when available'
                          : 'Plain text only',
                      selected: p.id == current,
                      onTap: () => Navigator.of(context).pop(p.id),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Lyrics source', style: tt.titleLarge),
          ),
          for (final p in LyricsProviderInfo.all)
            ListTile(
              title: Text(p.name),
              subtitle: Text(
                p.synced ? 'Synced when available' : 'Plain text only',
              ),
              trailing: p.id == current
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.of(context).pop(p.id),
            ),
        ],
      ),
    );
  }
}

/// "Lyrics options": timing shift (synced lyrics only) and romanization.
Future<void> _showLyricsOptionsSheet(
  BuildContext context, {
  required String trackId,
  required bool synced,
  required bool hasArabic,
}) => showAppSheet<void>(
  context: context,
  showDragHandle: !context.isApple,
  isScrollControlled: true,
  backgroundColor: context.isApple ? Colors.transparent : null,
  builder: (ctx) {
    final sheet = _LyricsOptionsSheet(
      trackId: trackId,
      synced: synced,
      hasArabic: hasArabic,
    );
    return ctx.isApple ? AppleGlassSheet(child: sheet) : sheet;
  },
);

/// Signed seconds with one decimal: "+0.5 s", "-1.0 s", "0.0 s".
String formatLyricsOffset(int ms) {
  if (ms == 0) return '0.0 s';
  final sign = ms > 0 ? '+' : '-';
  return '$sign${(ms.abs() / 1000).toStringAsFixed(1)} s';
}

class _LyricsOptionsSheet extends ConsumerWidget {
  const _LyricsOptionsSheet({
    required this.trackId,
    required this.synced,
    required this.hasArabic,
  });

  final String trackId;
  final bool synced;
  final bool hasArabic;

  static const int _step = 500;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final offset = ref.watch(lyricsOffsetProvider(trackId)).value ?? 0;
    final notifier = ref.read(lyricsOffsetProvider(trackId).notifier);
    final romanizeOn = ref.watch(lyricsRomanizeProvider);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(0, 0, 0, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Lyrics options', style: tt.titleLarge),
            ),
            if (synced) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
                child: Text(
                  'Timing',
                  style: tt.titleSmall?.copyWith(color: cs.primary),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      icon: const Icon(Icons.remove_rounded),
                      tooltip: 'Earlier 0.5 seconds',
                      onPressed: offset <= -LyricsDao.maxOffsetMs
                          ? null
                          : () => notifier.adjust(-_step),
                    ),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        label: 'Lyrics offset',
                        child: Text(
                          formatLyricsOffset(offset),
                          textAlign: TextAlign.center,
                          style: tt.titleLarge?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    IconButton.filledTonal(
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      icon: const Icon(Icons.add_rounded),
                      tooltip: 'Later 0.5 seconds',
                      onPressed: offset >= LyricsDao.maxOffsetMs
                          ? null
                          : () => notifier.adjust(_step),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Use Later if lyrics show up too early.',
                        style: tt.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: offset == 0 ? null : () => notifier.set(0),
                      child: const Text('Reset'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: const Text('Romanize Arabic and Persian'),
              subtitle: Text(
                hasArabic
                    ? 'Show Latin letters under non-Latin lyrics. Approximate.'
                    : 'No Arabic or Persian text in these lyrics',
              ),
              value: hasArabic && romanizeOn,
              onChanged: hasArabic
                  ? (on) => ref.read(lyricsRomanizeProvider.notifier).set(on)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Synced lines with the active one highlighted and kept in view.
class _SyncedLyrics extends ConsumerStatefulWidget {
  const _SyncedLyrics({
    super.key,
    required this.trackId,
    required this.lines,
    this.picked,
    this.onLongPress,
    this.onPicked,
  });

  final String trackId;
  final List<LyricLine> lines;

  /// The picked line indexes while selecting lines, else null. While it is
  /// set a tap picks or unpicks a line instead of seeking.
  final Set<int>? picked;

  /// A long press on line [index] starts the selection.
  final ValueChanged<int>? onLongPress;

  /// A tap on line [index] while selecting.
  final ValueChanged<int>? onPicked;

  @override
  ConsumerState<_SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends ConsumerState<_SyncedLyrics> {
  /// Where the active line sits in the viewport (0 top, 1 bottom): about a
  /// third from the top, like Apple Music.
  static const double _alignment = 0.33;

  static final SpringCurve _scrollSpring = SpringCurve(
    stiffness: 260,
    damping: 0.9,
  );

  /// After a manual scroll, auto-scroll waits this long before resuming.
  static const Duration _resumeAfter = Duration(seconds: 3);

  // One key per line, so the active line can be scrolled into view. The list
  // IS lazy (a ListView only builds lines near the viewport), so a far-away
  // line has no context until the list has been moved close to it first.
  final ScrollController _controller = ScrollController();
  List<GlobalKey> _keys = const [];
  List<LyricLine>? _keysFor;

  int _active = -1;
  bool _initialScrollDone = false;
  bool _pausedByUser = false;
  Timer? _resumeTimer;

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Largest number of "move closer, then re-check" rounds for a far line.
  static const int _maxApproach = 12;

  /// Scrolls so line [index] rests at the reading position. A line that is
  /// not built yet (far off screen) is first approached with an instant jump
  /// to an offset estimated from the lines that are built; once it exists, the
  /// exact position comes from its measured render box.
  void _scrollTo(int index, {bool animate = true, int attempt = 0}) {
    if (!mounted || index < 0 || index >= _keys.length) return;
    final target = _keys[index].currentContext;
    if (target == null || target.findRenderObject()?.attached != true) {
      if (attempt >= _maxApproach || !_controller.hasClients) return;
      if (!_approach(index)) return;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollTo(index, animate: animate, attempt: attempt + 1),
      );
      return;
    }
    final reduce = MediaQuery.disableAnimationsOf(target);
    Scrollable.ensureVisible(
      target,
      alignment: _alignment,
      duration: animate && !reduce ? _scrollSpring.duration : Duration.zero,
      // A damped spring, so the lines glide in and settle.
      curve: _scrollSpring,
    );
  }

  /// Jumps toward the unbuilt line [index] using measured heights of the built
  /// lines. Returns false when nothing could be measured.
  bool _approach(int index) {
    final position = _controller.position;
    var nearest = -1;
    var sumHeight = 0.0;
    var count = 0;
    for (var i = 0; i < _keys.length; i++) {
      final ro = _keys[i].currentContext?.findRenderObject();
      if (ro is! RenderBox || !ro.attached || !ro.hasSize) continue;
      sumHeight += ro.size.height;
      count++;
      if (nearest < 0 || (i - index).abs() < (nearest - index).abs()) {
        nearest = i;
      }
    }
    if (nearest < 0 || count == 0) return false;
    final ro = _keys[nearest].currentContext!.findRenderObject()! as RenderBox;
    final viewport = RenderAbstractViewport.maybeOf(ro);
    if (viewport == null) return false;
    final base = viewport.getOffsetToReveal(ro, 0).offset;
    final average = sumHeight / count;
    // Step by whole lines, stopping short of overshooting the build window.
    final estimate = base + (index - nearest) * average;
    final clamped = estimate.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((clamped - position.pixels).abs() < 1) return false;
    position.jumpTo(clamped);
    return true;
  }

  void _pauseAutoScroll() {
    _resumeTimer?.cancel();
    _resumeTimer = Timer(_resumeAfter, _resumeAutoScroll);
    if (!_pausedByUser) setState(() => _pausedByUser = true);
  }

  void _resumeAutoScroll() {
    _resumeTimer?.cancel();
    if (!mounted) return;
    setState(() => _pausedByUser = false);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo(_active));
  }

  void _seek(Duration time) {
    final current = ref.read(playerStateProvider).current;
    // Only the playing track can be seeked; other tracks are left alone.
    if (current?.id != widget.trackId) return;
    unawaited(ref.read(playerServiceProvider).seek(time));
  }

  static Duration _clampZero(Duration d) => d.isNegative ? Duration.zero : d;

  @override
  Widget build(BuildContext context) {
    final lines = widget.lines;
    if (!identical(_keysFor, lines)) {
      _keysFor = lines;
      _keys = List.generate(lines.length, (_) => GlobalKey());
      _initialScrollDone = false;
    }

    final ink = _Ink.of(context);
    final trackId = widget.trackId;
    // Positive offset shows lines later: line i is active once the position
    // passes line.time + offset.
    final offset = Duration(
      milliseconds: ref.watch(lyricsOffsetProvider(trackId)).value ?? 0,
    );
    final romanizeOn = ref.watch(lyricsRomanizeProvider);
    final active = ref.watch(
      playerStateProvider.select(
        (s) => s.current?.id == trackId
            ? activeLineIndex(lines, s.position - offset)
            : -1,
      ),
    );
    if (active != _active) {
      _active = active;
      if (active >= 0 && !_pausedByUser) {
        // The first scroll jumps; later ones animate.
        final animate = _initialScrollDone;
        _initialScrollDone = true;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scrollTo(active, animate: animate),
        );
      }
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => ShaderMask(
            // Lines fade in under the header instead of being cut off at its edge.
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [
                0,
                (64 / constraints.maxHeight).clamp(0.0, 1.0),
                (1 - 32 / constraints.maxHeight).clamp(0.0, 1.0),
                1,
              ],
            ).createShader(rect),
            child: NotificationListener<UserScrollNotification>(
              onNotification: (n) {
                if (n.direction != ScrollDirection.idle) _pauseAutoScroll();
                return false;
              },
              child: ListView(
                controller: _controller,
                // The active line rests a third from the top, so the list
                // ends with room for the last line to get there.
                padding: EdgeInsets.fromLTRB(
                  24,
                  constraints.maxHeight * 0.3,
                  24,
                  constraints.maxHeight * 0.6,
                ),
                children: [
                  for (var i = 0; i < lines.length; i++)
                    _LyricRow(
                      key: _keys[i],
                      line: lines[i],
                      active: i == active,
                      distance: active < 0 ? 99 : (i - active).abs(),
                      // Touching the list clears the blur, like Apple Music.
                      blurred: !_pausedByUser,
                      romanized: romanizeOn && hasArabicScript(lines[i].text)
                          ? romanize(lines[i].text)
                          : null,
                      // Seek to the time the line is shown at; while picking
                      // lines, a tap picks it.
                      picked: widget.picked?.contains(i),
                      onTap: widget.picked != null
                          ? () => widget.onPicked?.call(i)
                          : () => _seek(_clampZero(lines[i].time + offset)),
                      onLongPress: widget.onLongPress == null
                          ? null
                          : () => widget.onLongPress!(i),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_pausedByUser)
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: AppleGlassPill(
                tooltip: 'Jump to current line',
                onPressed: _resumeAutoScroll,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.my_location_rounded,
                      size: 18,
                      color: ink.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Jump to current line',
                      style: TextStyle(
                        color: ink.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LyricRow extends StatelessWidget {
  const _LyricRow({
    super.key,
    required this.line,
    required this.active,
    required this.onTap,
    this.distance = 99,
    this.blurred = true,
    this.romanized,
    this.picked,
    this.onLongPress,
  });

  final LyricLine line;
  final bool active;
  final VoidCallback onTap;

  /// Selection state while lines are being picked (true: picked), else null.
  final bool? picked;

  /// Starts the line selection; null when the list cannot select.
  final VoidCallback? onLongPress;

  /// Lines between this one and the active one (Apple style: only the lines
  /// near the active one are blurred).
  final int distance;

  /// False while the user scrolls by hand: every line is sharp then.
  final bool blurred;

  /// Latin transliteration shown under the line, or null for none.
  final String? romanized;

  /// Blur radius per line of distance from the active one (Apple style), and
  /// the most it reaches: the further a line is, the softer it gets.
  static const double _blurPerLine = 0.8;
  static const double _blurMax = 3.6;

  /// Lines further than this from the active one are off screen, so they are
  /// not blurred (saves a layer each).
  static const int _blurReach = 8;

  /// Apple Music look in both styles: big bold left-aligned lines. The active
  /// one is full strength with a soft glow and springs up to 103 %; the rest
  /// are dimmed (and, in the Apple style, blurred more the further they are
  /// from it). A gap between lines shows three breathing dots.
  @override
  Widget build(BuildContext context) {
    final apple = context.isApple;
    final ink = _Ink.of(context);
    final tt = Theme.of(context).textTheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 350);
    final empty = line.text.isEmpty;
    // Persian and Arabic lines read right to left, so they hang off the right
    // edge with their punctuation on the right.
    final rtl = hasArabicScript(line.text);
    final side = rtl ? Alignment.centerRight : Alignment.centerLeft;
    final color = active ? ink.primary : ink.tertiary;
    // Blur is part of the Apple look only.
    final heavy = context.heavyEffects;
    final blur = apple && heavy && !active && blurred && distance <= _blurReach
        ? math.min(distance * _blurPerLine, _blurMax)
        : 0.0;

    final body = empty
        ? _InstrumentalDots(active: active)
        : AnimatedDefaultTextStyle(
            duration: duration,
            curve: Curves.easeOutCubic,
            style: tt.headlineLarge!.copyWith(
              color: color,
              fontSize: 32,
              fontWeight: FontWeight.w800,
              height: 1.2,
              shadows: apple && heavy
                  ? [
                      Shadow(
                        color: active
                            ? const Color(0x59FFFFFF)
                            : const Color(0x00FFFFFF),
                        blurRadius: 16,
                      ),
                    ]
                  : null,
            ),
            child: Text(
              line.text,
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            ),
          );
    final roman = romanized;
    final content = roman == null || empty
        ? body
        : Column(
            crossAxisAlignment: rtl
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              body,
              const SizedBox(height: 4),
              AnimatedDefaultTextStyle(
                duration: duration,
                style: tt.bodyLarge!.copyWith(
                  color: color,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
                child: Text(roman),
              ),
            ],
          );

    return Semantics(
      button: true,
      label: empty
          ? 'Seek to ${formatDuration(line.time)}'
          : 'Seek to ${line.text}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: blur),
            duration: duration,
            curve: Curves.easeOutCubic,
            builder: (context, sigma, child) => sigma < 0.05
                ? child!
                : ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: sigma,
                      sigmaY: sigma,
                      tileMode: TileMode.decal,
                    ),
                    child: child,
                  ),
            // The active line springs up a little, anchored at its start.
            child: AnimatedScale(
              scale: active && !empty ? 1.03 : 1,
              alignment: side,
              duration: reduce ? Duration.zero : _scaleSpring.duration,
              curve: _scaleSpring,
              child: Align(
                alignment: side,
                child: picked == null
                    ? content
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            picked!
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 26,
                            color: picked! ? color : ink.tertiary,
                          ),
                          const SizedBox(width: 12),
                          Flexible(child: content),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static final SpringCurve _scaleSpring = SpringCurve(
    stiffness: 300,
    damping: 0.82,
  );
}

/// Three dots for an instrumental gap (Apple style look, both styles): they pulse while the gap
/// is the active line and rest dimmed otherwise.
class _InstrumentalDots extends StatefulWidget {
  const _InstrumentalDots({required this.active});

  final bool active;

  @override
  State<_InstrumentalDots> createState() => _InstrumentalDotsState();
}

class _InstrumentalDotsState extends State<_InstrumentalDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_InstrumentalDots old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _sync();
  }

  void _sync() {
    if (widget.active && ambientMotionEnabled(context)) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const ValueKey('instrumental-dots'),
      height: 40,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              // Each dot breathes (grows and brightens) in turn.
              Transform.scale(
                scale: widget.active ? 0.8 + 0.4 * _wave(i) : 0.8,
                child: Opacity(
                  opacity: widget.active ? _dotOpacity(i) : 0.35,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: PlayerInk.of(context).primary,
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox(width: 12, height: 12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 0..1 for dot [i]: they swell one after another within each pulse.
  double _wave(int i) {
    if (!_pulse.isAnimating) return 1;
    final t = (_pulse.value * 3 - i) % 3;
    final wave = t < 1 ? t : (t < 2 ? 2 - t : 0.0);
    return Curves.easeInOut.transform(wave.clamp(0.0, 1.0));
  }

  double _dotOpacity(int i) => 0.35 + 0.65 * _wave(i);
}

class _PlainLyrics extends ConsumerWidget {
  const _PlainLyrics({required this.text});

  final String text;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ink = _Ink.of(context);
    final tt = Theme.of(context).textTheme;
    final romanizeOn =
        ref.watch(lyricsRomanizeProvider) && hasArabicScript(text);
    // The same big bold type as synced lyrics, all lines at full strength
    // since none is active.
    final body = tt.titleLarge?.copyWith(
      color: ink.primary,
      fontSize: 24,
      fontWeight: FontWeight.w700,
      height: 1.35,
    );
    final romanStyle = body?.copyWith(
      color: ink.secondary,
      fontWeight: FontWeight.w600,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        Center(
          child: ConstrainedBox(
            // Prose measure: about 65 to 75 characters.
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Not synced',
                  style: tt.labelMedium?.copyWith(color: ink.secondary),
                ),
                const SizedBox(height: 12),
                if (!romanizeOn)
                  Align(
                    alignment: hasArabicScript(text)
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: SelectableText(
                      text,
                      style: body,
                      textDirection: hasArabicScript(text)
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                    ),
                  )
                else
                  for (final paragraph in text.split(_paragraphBreak))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        crossAxisAlignment: hasArabicScript(paragraph)
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            paragraph,
                            style: body,
                            textDirection: hasArabicScript(paragraph)
                                ? TextDirection.rtl
                                : TextDirection.ltr,
                          ),
                          if (hasArabicScript(paragraph)) ...[
                            const SizedBox(height: 4),
                            SelectableText(
                              romanize(paragraph),
                              style: romanStyle,
                            ),
                          ],
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A blank line (possibly with spaces) separates paragraphs.
final RegExp _paragraphBreak = RegExp(r'\n[ \t]*\n');

class _Instrumental extends StatelessWidget {
  const _Instrumental();

  @override
  Widget build(BuildContext context) {
    final ink = _Ink.of(context);
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.music_note_rounded, size: 48, color: ink.secondary),
          const SizedBox(height: 16),
          Text(
            'Instrumental',
            style: tt.titleMedium?.copyWith(color: ink.primary),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onTryAgain});

  final VoidCallback onTryAgain;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink.of(context);
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined, size: 48, color: ink.secondary),
            const SizedBox(height: 16),
            Text(
              'No lyrics found',
              style: tt.titleMedium?.copyWith(color: ink.primary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              "We looked on LRCLIB and in the file's tags.",
              style: tt.bodyMedium?.copyWith(color: ink.secondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: ink.primary),
              onPressed: onTryAgain,
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline error with a Retry action, in the place the user is looking.
class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ink = _Ink.of(context);
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: ink.panel,
            borderRadius: BorderRadius.circular(
              context.isApple ? AppleTokens.cellRadius : 16,
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.cloud_off_rounded, color: ink.onPanel),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: tt.bodyMedium?.copyWith(color: ink.onPanel),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: ink.onPanel),
                onPressed: onRetry,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Placeholder lines while the lookup runs; no spinner.
class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) {
    final c = PlayerInk.of(context).fill;
    return Semantics(
      label: 'Loading lyrics',
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final f in const [0.8, 0.6, 0.9, 0.5, 0.75, 0.65])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: FractionallySizedBox(
                    widthFactor: f,
                    alignment: Alignment.centerLeft,
                    child: Container(
                      height: 24,
                      decoration: BoxDecoration(
                        color: c,
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Scrubber and transport for the song shown, wired to the real player: seek,
/// previous, play / pause, next. When the shown song is not the one playing
/// (opened from a song's menu, or nothing is playing) the scrubber rests at 0
/// and play starts that song.
class _TransportBar extends ConsumerStatefulWidget {
  const _TransportBar({required this.track});

  final Track track;

  @override
  ConsumerState<_TransportBar> createState() => _TransportBarState();
}

class _TransportBarState extends ConsumerState<_TransportBar> {
  /// Scrubber position while the user drags; null when not dragging.
  double? _dragMs;

  PlayerService get _player => ref.read(playerServiceProvider);

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final s = ref.watch(playerStateProvider);
    final isCurrent = s.current?.id == track.id;
    final position = isCurrent ? s.position : Duration.zero;
    final total = isCurrent && s.duration > Duration.zero
        ? s.duration
        : track.duration;
    final totalMs = total.inMilliseconds;
    final max = totalMs > 0 ? totalMs.toDouble() : 1.0;
    final shownMs = (_dragMs ?? position.inMilliseconds.toDouble()).clamp(
      0.0,
      max,
    );
    final seekable = isCurrent && totalMs > 0;
    final hasQueue = s.current != null;

    void playPause() {
      if (isCurrent) {
        unawaited(_player.togglePlay());
      } else {
        unawaited(_player.playQueue([track]));
      }
    }

    ValueChanged<double>? onChanged = seekable
        ? (v) => setState(() => _dragMs = v)
        : null;
    ValueChanged<double>? onChangeEnd = seekable
        ? (v) {
            setState(() => _dragMs = null);
            unawaited(_player.seek(Duration(milliseconds: v.round())));
          }
        : null;
    void seekBy(Duration d) => unawaited(
      _player.seek(
        Duration(
          milliseconds: (shownMs + d.inMilliseconds).clamp(0, max).round(),
        ),
      ),
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 4, 28, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppleScrubber(
              position: shownMs,
              total: total,
              playing: isCurrent && s.playing && !s.buffering,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
              onSeekBy: seekable ? seekBy : null,
            ),
            AppleTransport(
              playSize: 64,
              skipSize: 36,
              playing: isCurrent && s.playing,
              loading: isCurrent && s.buffering,
              onPrevious: hasQueue ? () => unawaited(_player.previous()) : null,
              onPlayPause: playPause,
              onNext: hasQueue ? () => unawaited(_player.next()) : null,
            ),
          ],
        ),
      ),
    );
  }
}
