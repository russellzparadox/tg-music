import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../lyrics/lyrics_service.dart';
import '../lyrics/romanize.dart' show hasArabicScript;
import '../state/lyrics_providers.dart';
import '../state/providers.dart';
import '../state/ui_providers.dart';
import '../ui/util/errors.dart';
import '../ui/widgets/apple_list.dart';
import 'clip_service.dart';
import 'share_card.dart' show shareCoverProvider;
import 'share_service.dart';
import 'share_sheet.dart' show shareCaption;

/// Shown in place of the clip controls when the song has no local file.
const String clipNeedsDownloadText = 'Clips need the song downloaded';

/// Clip lengths the segment picker offers, in seconds.
const List<int> clipLengthsSeconds = [15, 30];

/// The start time that leaves a whole clip inside a song [songMs] long.
int maxClipStartMs(int songMs, int clipMs) => math.max(0, songMs - clipMs);

/// The clip length for a song [songMs] long: [seconds], or the whole song
/// when it is shorter. An unknown length (0) keeps [seconds].
int clipLengthMs(int songMs, int seconds) {
  final wanted = seconds * 1000;
  return songMs > 0 && songMs < wanted ? songMs : wanted;
}

/// Song time of the first selected lyric line, shifted by the track's lyrics
/// offset. [selected] is in song order, as the lyrics screen sends it. Null
/// when nothing is selected or the line is not in [lines].
int? selectedLineTimeMs(
  List<LyricLine> lines,
  List<String> selected,
  int offsetMs,
) {
  if (selected.isEmpty) return null;
  final first = selected.first.trim();
  for (final line in lines) {
    if (line.text.trim() == first) {
      return math.max(0, line.time.inMilliseconds + offsetMs);
    }
  }
  return null;
}

/// Where the clip starts when the user has not moved the slider: the first
/// selected line, else the playback position of this song, else the song's
/// beginning. Kept inside [maxStartMs].
int defaultClipStartMs({
  int? selectedLineMs,
  int? playbackMs,
  required int maxStartMs,
}) {
  final raw = selectedLineMs ?? playbackMs ?? 0;
  return raw.clamp(0, maxStartMs);
}

/// The lyric lines the clip shows, with times in song time (what the native
/// encoder expects). That is the line active at [startMs], then every line
/// that starts before the end of the window. [lines] must be time-sorted, as
/// [parseLrc] returns them.
List<ClipLyricLine> clipLyricsFor({
  required List<LyricLine> lines,
  required int offsetMs,
  required int startMs,
  required int durationMs,
}) {
  final endMs = startMs + durationMs;
  final times = [for (final l in lines) l.time.inMilliseconds + offsetMs];
  var first = -1;
  for (var i = 0; i < times.length; i++) {
    if (times[i] > startMs) break;
    first = i;
  }
  final out = <ClipLyricLine>[];
  for (var i = math.max(first, 0); i < times.length; i++) {
    if (times[i] >= endMs) break;
    out.add(ClipLyricLine(timeMs: math.max(0, times[i]), text: lines[i].text));
  }
  return out;
}

/// m:ss for a song time in milliseconds.
String clipClock(int ms) {
  final s = (ms / 1000).floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// The sentence shown for a failed encode, by the native error code.
String clipErrorText(ClipException e) => switch (e.code) {
  'BUSY' => 'Another clip is still being made. Try again in a moment.',
  'BAD_ARGS' => "This song can't be clipped. Try another part of it.",
  _ => "Couldn't make the clip. Try again.",
};

/// Paints [ClipBackground] off screen to a 720x1280 PNG in [directory].
typedef ClipBackgroundRenderer = Future<File> Function(
  BuildContext context,
  Track track,
  Directory directory,
);

/// The background renderer of the app. Tests override it with a fake.
final clipBackgroundRendererProvider = Provider<ClipBackgroundRenderer>(
  (ref) => renderClipBackground,
);

/// The clip background: the blurred cover, the cover art, the title and the
/// artist. No lyrics and no footer: the native encoder draws the lyrics and
/// the progress bar over it.
class ClipBackground extends StatelessWidget {
  const ClipBackground({super.key, required this.track});

  static const double width = 720;
  static const double height = 1280;

  final Track track;

  @override
  Widget build(BuildContext context) {
    final cover = shareCoverProvider(track);
    final fallback = const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2C2A4A), Color(0xFF0E0E16)],
        ),
      ),
    );
    final artist = track.artist.trim();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cover == null)
              fallback
            else
              ClipRect(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: 70,
                    sigmaY: 70,
                    tileMode: TileMode.clamp,
                  ),
                  // Scaled up so the blur never shows the soft edges.
                  child: Transform.scale(
                    scale: 1.3,
                    child: Image(
                      image: cover,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => fallback,
                    ),
                  ),
                ),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x66000000),
                    Color(0x33000000),
                    Color(0xCC000000),
                  ],
                  stops: [0, 0.4, 1],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(60, 150, 60, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: _ClipCover(image: cover, size: 400)),
                  const SizedBox(height: 48),
                  _line(
                    track.title,
                    const TextStyle(
                      color: Colors.white,
                      fontSize: 52,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                    ),
                    maxLines: 2,
                  ),
                  const SizedBox(height: 8),
                  if (artist.isNotEmpty)
                    _line(
                      artist,
                      TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 34,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                      maxLines: 1,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _line(String text, TextStyle style, {required int maxLines}) {
    return Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textDirection: hasArabicScript(text)
          ? TextDirection.rtl
          : TextDirection.ltr,
      textAlign: TextAlign.start,
      style: style,
    );
  }
}

class _ClipCover extends StatelessWidget {
  const _ClipCover({required this.image, required this.size});

  final ImageProvider? image;
  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.06);
    final cover = image;
    final placeholder = ColoredBox(
      color: const Color(0x33FFFFFF),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: size * 0.4,
          color: Colors.white70,
        ),
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x88000000),
            blurRadius: 60,
            offset: Offset(0, 24),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: cover == null
            ? placeholder
            : Image(
                image: cover,
                fit: BoxFit.cover,
                width: size,
                height: size,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

/// Paints [ClipBackground] off screen at its own 720x1280 size and writes it
/// to [directory]. Mirrors `renderShareCard`. Throws when it cannot paint.
Future<File> renderClipBackground(
  BuildContext context,
  Track track,
  Directory directory,
) async {
  // Read before the first await: the context is not used across the gap.
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final provider = shareCoverProvider(track);
  if (provider != null) {
    try {
      await precacheImage(
        provider,
        context,
      ).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }
  if (overlay == null) throw StateError('No overlay to paint the clip');

  final boundaryKey = GlobalKey();
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -(ClipBackground.width + 4000),
      top: 0,
      child: IgnorePointer(
        child: RepaintBoundary(
          key: boundaryKey,
          child: ClipBackground(track: track),
        ),
      ),
    ),
  );

  overlay.insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || boundary.debugNeedsPaint) {
      throw StateError('The clip background did not paint');
    }
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('The clip background has no pixels');
      final safeId = track.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final file = File(p.join(directory.path, 'clip_bg_$safeId.png'));
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return file;
    } finally {
      image.dispose();
    }
  } finally {
    entry.remove();
  }
}

/// The Clip tab for a song with a local file: the segment picker (start
/// slider, 15 s / 30 s), a preview of the lyric lines in the window, and
/// Create, which encodes the MP4 and shares it.
class ClipTab extends ConsumerStatefulWidget {
  const ClipTab({super.key, required this.track, this.lyricLines = const []});

  /// A downloaded track: its localPath is the audio the clip is cut from.
  final Track track;

  /// Lyric lines the user picked on the lyrics screen, in song order.
  final List<String> lyricLines;

  @override
  ConsumerState<ClipTab> createState() => _ClipTabState();
}

class _ClipTabState extends ConsumerState<ClipTab> {
  int _seconds = clipLengthsSeconds.first;

  /// Set once the user moves the slider; until then the default applies.
  int? _pickedStartMs;

  /// Playback position when the tab opened, if this is the playing song.
  int? _playbackMs;

  bool _encoding = false;
  bool _cancelRequested = false;
  double? _progress;
  ClipService? _clips;
  StreamSubscription<double>? _progressSub;

  @override
  void initState() {
    super.initState();
    final player = ref.read(playerStateProvider);
    if (player.current?.id == widget.track.id) {
      _playbackMs = player.position.inMilliseconds;
    }
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    // Closing the sheet stops a clip that is still being made.
    if (_encoding) unawaited(_clips?.cancel());
    super.dispose();
  }

  int get _songMs => widget.track.duration.inMilliseconds;
  int get _clipMs => clipLengthMs(_songMs, _seconds);
  int get _maxStartMs => maxClipStartMs(_songMs, _clipMs);

  void _notify(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
    );
  }

  /// Stops listening to progress. Not awaited: the share must not wait on the
  /// channel's cancel.
  void _stopProgress() {
    final sub = _progressSub;
    _progressSub = null;
    unawaited(sub?.cancel());
  }

  void _cancel() {
    _cancelRequested = true;
    unawaited(_clips?.cancel());
  }

  Future<void> _create({
    required int startMs,
    required int clipMs,
    required List<LyricLine> lines,
    required int offsetMs,
  }) async {
    final track = widget.track;
    final audio = track.localPath;
    if (_encoding || audio == null || audio.isEmpty) return;

    final clips = ref.read(clipServiceProvider);
    final shares = ref.read(shareServiceProvider);
    final renderBackground = ref.read(clipBackgroundRendererProvider);
    final clipLyrics = clipLyricsFor(
      lines: lines,
      offsetMs: offsetMs,
      startMs: startMs,
      durationMs: clipMs,
    );

    setState(() {
      _encoding = true;
      _cancelRequested = false;
      _progress = null;
      _clips = clips;
    });
    try {
      final dir = await shares.shareDirectory();
      if (!mounted || _cancelRequested) return;
      final background = await renderBackground(context, track, dir);
      if (!mounted || _cancelRequested) return;

      final safeId = track.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final outPath = p.join(dir.path, 'clip_${safeId}_${startMs}_$clipMs.mp4');
      // Listen before encoding, so no progress event is missed.
      _progressSub = clips.progress.listen((value) {
        if (mounted) setState(() => _progress = value);
      });
      final path = await clips.encode(
        audioPath: audio,
        startMs: startMs,
        durationMs: clipMs,
        backgroundPng: background.path,
        lyrics: clipLyrics,
        title: track.title,
        artist: track.artist,
        outPath: outPath,
      );
      _stopProgress();
      if (!mounted) return;
      final opened = await shares.shareFile(
        path: path,
        mimeType: 'video/mp4',
        text: shareCaption(track),
        preferTelegram: true,
      );
      if (!opened) _notify("Couldn't open the share sheet");
    } on ClipCancelledException {
      // The user stopped it: nothing to report.
    } on MissingPluginException {
      _notify('Clips are only available on Android.');
    } on ClipException catch (e) {
      _notify(clipErrorText(e));
    } catch (e) {
      _notify(friendlyError(e));
    } finally {
      _stopProgress();
      if (mounted) {
        setState(() {
          _encoding = false;
          _cancelRequested = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.track.id;
    final lookup = ref.watch(
      lyricsProvider((trackId: id, forceRefresh: false)),
    );
    final stored = ref.watch(lyricsLocalProvider(id)).value;
    final Lyrics? lyrics = lookup.value ?? stored;
    final lines = lyrics != null && lyrics.synced
        ? lyrics.lines
        : const <LyricLine>[];
    final offsetMs = ref.watch(lyricsOffsetProvider(id)).value ?? 0;

    final clipMs = _clipMs;
    final maxStart = _maxStartMs;
    final defaultStart = defaultClipStartMs(
      selectedLineMs: selectedLineTimeMs(lines, widget.lyricLines, offsetMs),
      playbackMs: _playbackMs,
      maxStartMs: maxStart,
    );
    final startMs = (_pickedStartMs ?? defaultStart).clamp(0, maxStart);
    final endMs = startMs + clipMs;

    final tt = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final sliderMax = maxStart > 0 ? maxStart / 1000.0 : 1.0;

    final window = clipLyricsFor(
      lines: lines,
      offsetMs: offsetMs,
      startMs: startMs,
      durationMs: clipMs,
    ).where((l) => l.text.trim().isNotEmpty).toList();

    final String preview;
    if (lookup.isLoading && lyrics == null) {
      preview = 'Loading lyrics…';
    } else if (lines.isEmpty) {
      preview = 'No synced lyrics for this song. The clip shows the cover and the progress bar.';
    } else if (window.isEmpty) {
      preview = 'No lyrics in this part of the song.';
    } else {
      preview = '';
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppleSegmented<int>(
          value: _seconds,
          options: [for (final s in clipLengthsSeconds) (s, '$s s')],
          onChanged: (s) {
            if (!_encoding) setState(() => _seconds = s);
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text('Start', style: tt.titleSmall),
            const Spacer(),
            Text(
              '${clipClock(startMs)} – ${clipClock(endMs)}',
              style: tt.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        Slider(
          value: (startMs / 1000.0).clamp(0.0, sliderMax),
          min: 0,
          max: sliderMax,
          onChanged: _encoding || maxStart == 0
              ? null
              : (v) => setState(() => _pickedStartMs = v.round() * 1000),
        ),
        const SizedBox(height: 8),
        Container(
          constraints: const BoxConstraints(minHeight: 96),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          child: preview.isNotEmpty
              ? Text(
                  preview,
                  textAlign: TextAlign.center,
                  style: tt.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < window.length && i < 6; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          window[i].text,
                          textAlign: TextAlign.center,
                          textDirection: hasArabicScript(window[i].text)
                              ? TextDirection.rtl
                              : TextDirection.ltr,
                          style: tt.titleMedium?.copyWith(
                            fontWeight: i == 0
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: i == 0
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        if (_encoding) ...[
          LinearProgressIndicator(value: _progress),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  _progress == null
                      ? 'Preparing the clip…'
                      : 'Making the clip ${(_progress! * 100).round()}%',
                  style: tt.bodyMedium,
                ),
              ),
              TextButton(onPressed: _cancel, child: const Text('Cancel')),
            ],
          ),
        ] else
          FilledButton.icon(
            onPressed: () => _create(
              startMs: startMs,
              clipMs: clipMs,
              lines: lines,
              offsetMs: offsetMs,
            ),
            icon: const Icon(Icons.movie_creation_outlined),
            label: const Text('Create clip'),
          ),
      ],
    );
  }
}

/// Shown instead of [ClipTab] when the song has no local file. Downloads it
/// when the app can (Telegram and device songs; YouTube songs have no
/// Telegram file here) and reports the new track through [onDownloaded].
class ClipNeedsDownload extends ConsumerStatefulWidget {
  const ClipNeedsDownload({
    super.key,
    required this.track,
    required this.onDownloaded,
  });

  final Track track;
  final ValueChanged<Track> onDownloaded;

  @override
  ConsumerState<ClipNeedsDownload> createState() => _ClipNeedsDownloadState();
}

class _ClipNeedsDownloadState extends ConsumerState<ClipNeedsDownload> {
  bool _busy = false;

  Future<void> _download() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await ref
          .read(downloadServiceProvider)
          .ensureLocal(widget.track);
      if (!mounted) return;
      widget.onDownloaded(updated);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(friendlyError(e)),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.download_outlined,
            size: 40,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            clipNeedsDownloadText,
            textAlign: TextAlign.center,
            style: tt.titleMedium,
          ),
          if (!widget.track.isYoutube) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _download,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download_outlined),
              label: const Text('Download'),
            ),
          ],
        ],
      ),
    );
  }
}
