import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../data/lyrics_dao.dart';
import '../../lyrics/lrc_parser.dart';
import '../../lyrics/lyrics_provider.dart';
import '../../lyrics/lyrics_service.dart';
import '../../lyrics/romanize.dart';
import '../../state/lyrics_providers.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/expressive_play_button.dart';

/// Full-screen lyrics (feature E). Follows the player: when the playing track
/// changes while this screen is open, the lyrics switch to it.
class LyricsScreen extends ConsumerStatefulWidget {
  const LyricsScreen({super.key, required this.track});

  final Track track;

  @override
  ConsumerState<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends ConsumerState<LyricsScreen> {
  late Track _track = widget.track;

  /// Set by "Try again" on the not-found state, so the next lookup goes past
  /// the cache.
  bool _forceRefresh = false;

  /// True while a provider picked from the source menu is being asked.
  bool _switching = false;

  LyricsRequest get _request =>
      (trackId: _track.id, forceRefresh: _forceRefresh);

  void _retry() => ref.invalidate(lyricsProvider(_request));

  void _tryAgain() {
    ref.invalidate(lyricsProvider(_request));
    setState(() => _forceRefresh = true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<Track?>(playerStateProvider.select((s) => s.current), (
      previous,
      next,
    ) {
      if (next == null || next.id == _track.id) return;
      setState(() {
        _track = next;
        _forceRefresh = false;
      });
    });

    final tt = Theme.of(context).textTheme;
    final lyrics = ref.watch(lyricsProvider(_request));
    final shown = lyrics.value;
    final hasOptions = shown != null && !shown.instrumental;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _track.title,
              style: tt.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              _track.artist,
              style: tt.bodyMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          if (!lyrics.isLoading)
            IconButton(
              icon: const Icon(Icons.travel_explore_rounded),
              tooltip: 'Lyrics source',
              onPressed: _switching ? null : _pickSource,
            ),
          if (hasOptions)
            IconButton(
              icon: const Icon(Icons.tune_rounded),
              tooltip: 'Lyrics options',
              onPressed: () => _showLyricsOptionsSheet(
                context,
                trackId: _track.id,
                synced: shown.synced,
                hasArabic: _hasArabic(shown),
              ),
            ),
        ],
      ),
      body: lyrics.when(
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
      ),
      bottomNavigationBar: _TransportBar(track: _track),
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
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => _SourceSheet(current: current),
    );
    if (picked == null || !mounted) return;
    final info = LyricsProviderInfo.byId(picked);
    final name = info?.name ?? picked;
    final messenger = ScaffoldMessenger.of(context);
    final track = _track;
    setState(() => _switching = true);
    try {
      final found = await ref.read(lyricsServiceProvider).fetchFrom(track, picked);
      if (!mounted || track.id != _track.id) return;
      if (found == null) {
        messenger.showSnackBar(
          SnackBar(content: Text('$name has no lyrics for this song')),
        );
      } else {
        final old = _request;
        setState(() => _forceRefresh = false);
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
      );
    }
    return _PlainLyrics(text: value.plain ?? '');
  }
}

/// "Lyrics from NetEase", under the lyrics; tapping opens the source menu.
class _SourceLabel extends StatelessWidget {
  const _SourceLabel({required this.source, required this.onTap});

  final String source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                'Lyrics from ${LyricsProviderInfo.labelFor(source)}',
                style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down_rounded,
                size: 18, color: cs.onSurfaceVariant),
          ],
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
              subtitle: Text(p.synced ? 'Synced when available' : 'Plain text only'),
              trailing: p.id == current ? const Icon(Icons.check_rounded) : null,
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
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _LyricsOptionsSheet(
    trackId: trackId,
    synced: synced,
    hasArabic: hasArabic,
  ),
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
  const _SyncedLyrics({super.key, required this.trackId, required this.lines});

  final String trackId;
  final List<LyricLine> lines;

  @override
  ConsumerState<_SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends ConsumerState<_SyncedLyrics> {
  /// Where the active line sits in the viewport (0 top, 1 bottom).
  static const double _alignment = 0.38;

  /// After a manual scroll, auto-scroll waits this long before resuming.
  static const Duration _resumeAfter = Duration(seconds: 3);

  // One key per line, so the active line can be scrolled into view. The list
  // is not lazy: an off-screen line must have a built context to scroll to.
  List<GlobalKey> _keys = const [];
  List<LyricLine>? _keysFor;

  int _active = -1;
  bool _initialScrollDone = false;
  bool _pausedByUser = false;
  Timer? _resumeTimer;

  @override
  void dispose() {
    _resumeTimer?.cancel();
    super.dispose();
  }

  void _scrollTo(int index, {bool animate = true}) {
    if (!mounted || index < 0 || index >= _keys.length) return;
    final target = _keys[index].currentContext;
    if (target == null) return;
    final reduce = MediaQuery.disableAnimationsOf(target);
    Scrollable.ensureVisible(
      target,
      alignment: _alignment,
      duration: animate && !reduce
          ? const Duration(milliseconds: 350)
          : Duration.zero,
      curve: Curves.easeOutCubic,
    );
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
          builder: (context, constraints) =>
              NotificationListener<UserScrollNotification>(
                onNotification: (n) {
                  if (n.direction != ScrollDirection.idle) _pauseAutoScroll();
                  return false;
                },
                child: ListView(
                  padding: EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: constraints.maxHeight / 2,
                  ),
                  children: [
                    for (var i = 0; i < lines.length; i++)
                      _LyricRow(
                        key: _keys[i],
                        line: lines[i],
                        active: i == active,
                        romanized: romanizeOn && hasArabicScript(lines[i].text)
                            ? romanize(lines[i].text)
                            : null,
                        // Seek to the time the line is shown at.
                        onTap: () => _seek(_clampZero(lines[i].time + offset)),
                      ),
                  ],
                ),
              ),
        ),
        if (_pausedByUser)
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: FilledButton.tonalIcon(
                onPressed: _resumeAutoScroll,
                icon: const Icon(Icons.my_location_rounded),
                label: const Text('Jump to current line'),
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
    this.romanized,
  });

  final LyricLine line;
  final bool active;
  final VoidCallback onTap;

  /// Latin transliteration shown under the line, or null for none.
  final String? romanized;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 220);
    final empty = line.text.isEmpty;

    final body = empty
        ? SizedBox(
            height: 24,
            child: Center(
              child: Icon(
                Icons.music_note_rounded,
                size: 20,
                color: active ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          )
        : AnimatedDefaultTextStyle(
            duration: duration,
            style: tt.headlineSmall!.copyWith(
              color: active ? cs.onSurface : cs.onSurfaceVariant,
              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            ),
            child: Text(line.text),
          );
    final roman = romanized;
    final content = roman == null || empty
        ? body
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              body,
              const SizedBox(height: 4),
              Text(
                roman,
                style: tt.bodyLarge?.copyWith(
                  color: active ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          );

    return Semantics(
      button: true,
      label: empty
          ? 'Seek to ${formatDuration(line.time)}'
          : 'Seek to ${line.text}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: AnimatedOpacity(
            opacity: active || empty ? 1 : 0.6,
            duration: duration,
            child: Align(alignment: Alignment.centerLeft, child: content),
          ),
        ),
      ),
    );
  }
}

class _PlainLyrics extends ConsumerWidget {
  const _PlainLyrics({required this.text});

  final String text;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final romanizeOn =
        ref.watch(lyricsRomanizeProvider) && hasArabicScript(text);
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
                  style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                if (!romanizeOn)
                  SelectableText(
                    text,
                    style: tt.bodyLarge?.copyWith(height: 1.6),
                  )
                else
                  for (final paragraph in text.split(_paragraphBreak))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            paragraph,
                            style: tt.bodyLarge?.copyWith(height: 1.6),
                          ),
                          if (hasArabicScript(paragraph)) ...[
                            const SizedBox(height: 4),
                            SelectableText(
                              romanize(paragraph),
                              style: tt.bodyLarge?.copyWith(
                                height: 1.6,
                                color: cs.onSurfaceVariant,
                              ),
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
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.music_note_rounded, size: 48, color: cs.onSurfaceVariant),
          const SizedBox(height: 16),
          Text('Instrumental', style: tt.titleMedium),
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
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined, size: 48, color: cs.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              'No lyrics found',
              style: tt.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              "We looked on LRCLIB and in the file's tags.",
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TextButton(onPressed: onTryAgain, child: const Text('Try again')),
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
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Icon(Icons.cloud_off_rounded, color: cs.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: tt.bodyMedium?.copyWith(color: cs.onErrorContainer),
                ),
              ),
              TextButton(onPressed: onRetry, child: const Text('Retry')),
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
    final c = Theme.of(context).colorScheme.surfaceContainerHigh;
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

/// Position and the same play/pause control as the player, so playback can be
/// controlled without leaving the screen.
class _TransportBar extends ConsumerWidget {
  const _TransportBar({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(playerStateProvider);
    final tt = Theme.of(context).textTheme;
    final isCurrent = s.current?.id == track.id;
    final position = isCurrent ? s.position : Duration.zero;
    final total = isCurrent && s.duration > Duration.zero
        ? s.duration
        : track.duration;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${formatDuration(position)} / ${formatDuration(total)}',
                style: tt.labelLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            ExpressivePlayButton(
              size: 48,
              playing: isCurrent && s.playing,
              loading: isCurrent && s.buffering,
              onPressed: () {
                final player = ref.read(playerServiceProvider);
                if (isCurrent) {
                  unawaited(player.togglePlay());
                } else {
                  unawaited(player.playQueue([track]));
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}
