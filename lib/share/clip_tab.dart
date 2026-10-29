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
import 'share_style.dart';

/// Shown in place of the clip controls when the song has no local file.
const String clipNeedsDownloadText = 'Clips need the song downloaded';

/// Clip lengths the segment picker offers, in seconds.
const List<int> clipLengthsSeconds = [15, 30];

/// How long before a line's time a clip starts, so the line lands just after
/// the cut.
const int clipLeadMs = 300;

/// How long the last line of a song is shown when no line follows it.
const int clipLastLineTailMs = 6000;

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

/// A clip window in song time. [trimmed] is set when the end had to be pulled
/// back, or cut, to stay within [ClipService.maxDurationMs].
class ClipWindow {
  const ClipWindow({
    required this.startMs,
    required this.endMs,
    this.trimmed = false,
  });

  final int startMs;
  final int endMs;
  final bool trimmed;

  int get durationMs => endMs - startMs;
}

/// Song times of [lines] shifted by [offsetMs], never below 0. Sorted, as
/// [lines] are.
List<int> lineTimesMs(List<LyricLine> lines, int offsetMs) => [
  for (final l in lines) math.max(0, l.time.inMilliseconds + offsetMs),
];

/// Where a clip that begins on the line at [lineMs] starts: a little before
/// the line, never below 0.
int clipLeadStartMs(int lineMs) => math.max(0, lineMs - clipLeadMs);

/// Snaps a clip that starts at [startMs] and wants [wantedMs] to whole lines.
///
/// The end is the start of the line after the last line that begins inside
/// the wanted window, so that line plays fully. When no line follows it, the
/// end is [clipLastLineTailMs] after it, within [songMs] (when known). When no
/// line begins inside the window, the end is the wanted one.
///
/// Over [ClipService.maxDurationMs] the end snaps back to the latest line start
/// inside the cap. Only a single line longer than the cap is cut mid-line.
/// [timesMs] must be sorted.
ClipWindow snapClipWindow({
  required List<int> timesMs,
  required int startMs,
  required int wantedMs,
  required int songMs,
}) {
  const capMs = ClipService.maxDurationMs;
  final n = timesMs.length;
  final rawEnd = startMs + wantedMs;

  var last = -1;
  for (var i = 0; i < n && timesMs[i] < rawEnd; i++) {
    if (timesMs[i] >= startMs) last = i;
  }

  var end = rawEnd;
  if (last >= 0) {
    if (last + 1 < n) {
      end = timesMs[last + 1];
    } else {
      final tail = timesMs[last] + clipLastLineTailMs;
      end = songMs > 0 ? math.min(songMs, tail) : tail;
    }
  }
  if (songMs > 0) end = math.min(end, math.max(songMs, startMs + 1));

  var trimmed = false;
  if (end - startMs > capMs) {
    trimmed = true;
    // Cut at the cap unless a line starts in (start, start + cap]: then end
    // there, which keeps every line before it whole.
    end = startMs + capMs;
    for (var i = n - 1; i >= 0; i--) {
      if (timesMs[i] > startMs && timesMs[i] <= startMs + capMs) {
        end = timesMs[i];
        break;
      }
    }
  }
  return ClipWindow(startMs: startMs, endMs: end, trimmed: trimmed);
}

/// A picked range of synced lines: indices into the lines, both inclusive.
typedef LyricRange = ({int first, int last});

/// The clip window for the lines of [range]. It starts a little before the
/// first line and ends where the line after the last one starts. Null when
/// that would be longer than the clip cap.
ClipWindow? lyricRangeWindow({
  required List<int> timesMs,
  required LyricRange range,
  required int songMs,
}) {
  final startMs = clipLeadStartMs(timesMs[range.first]);
  // Wants everything up to the start of the last picked line.
  final wantedMs = timesMs[range.last] - startMs + 1;
  final window = snapClipWindow(
    timesMs: timesMs,
    startMs: startMs,
    wantedMs: wantedMs,
    songMs: songMs,
  );
  return window.trimmed ? null : window;
}

/// The range of [lines] whose text is one of [picked] (the lines the user
/// picked on the lyrics screen). Null when none match.
LyricRange? matchedLyricRange(List<LyricLine> lines, List<String> picked) {
  final texts = {
    for (final s in picked)
      if (s.trim().isNotEmpty) s.trim(),
  };
  int? first;
  int? last;
  for (var i = 0; i < lines.length; i++) {
    if (texts.contains(lines[i].text.trim())) {
      first ??= i;
      last = i;
    }
  }
  if (first == null) return null;
  return (first: first, last: last ?? first);
}

/// The lyric colours and alignment of a clip made in [style]: the text colour
/// of the style, its dimmed colour for the other lines, and the alignment.
ClipTextStyle clipTextStyleFor(ShareStyle style, Color? dominant) =>
    ClipTextStyle(
      textArgb: style.textColor(dominant).toARGB32(),
      dimArgb: style.dimTextColor(dominant).withValues(alpha: 0.6).toARGB32(),
      align: style.lyricAlign == TextAlign.center
          ? ClipTextAlign.center
          : ClipTextAlign.start,
    );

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

/// Paints [ClipBackground] off screen to a 720x1280 PNG in [directory], in
/// the look of [style] over [dominant].
typedef ClipBackgroundRenderer = Future<File> Function(
  BuildContext context,
  Track track,
  Directory directory, {
  required ShareStyle style,
  Color? dominant,
});

/// The background renderer of the app. Tests override it with a fake.
final clipBackgroundRendererProvider = Provider<ClipBackgroundRenderer>(
  (ref) => renderClipBackground,
);

/// The clip background: the share style's background, the cover art, the
/// title and the artist, in the style's text colours. No lyrics and no footer:
/// the native encoder draws the lyrics and the progress bar over it.
class ClipBackground extends StatelessWidget {
  const ClipBackground({
    super.key,
    required this.track,
    this.style = ShareStyle.classic,
    this.dominant,
  });

  static const double width = 720;
  static const double height = 1280;

  final Track track;
  final ShareStyle style;
  final Color? dominant;

  @override
  Widget build(BuildContext context) {
    final cover = shareCoverProvider(track);
    final textColor = style.textColor(dominant);
    final dimColor = style.dimTextColor(dominant);
    final artist = track.artist.trim();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ShareStyleBackground(
              style: style,
              cover: cover,
              dominant: dominant,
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
                    TextStyle(
                      color: textColor,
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
                        color: dimColor,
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
  Directory directory, {
  required ShareStyle style,
  Color? dominant,
}) async {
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
          child: ClipBackground(track: track, style: style, dominant: dominant),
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

/// How the clip tab picks its window: by the synced lyric lines, or by time.
enum _ClipMode { lyrics, time }

/// The Clip tab for a song with a local file. With synced lyrics, the user
/// picks lines (Lyrics) or a start time (Time); without them, only Time, with
/// the 15 s / 30 s picker. Create encodes the MP4 and shares it.
class ClipTab extends ConsumerStatefulWidget {
  const ClipTab({
    super.key,
    required this.track,
    this.lyricLines = const [],
    this.style = ShareStyle.classic,
  });

  /// A downloaded track: its localPath is the audio the clip is cut from.
  final Track track;

  /// Lyric lines the user picked on the lyrics screen, in song order.
  final List<String> lyricLines;

  /// The share style the sheet has chosen.
  final ShareStyle style;

  @override
  ConsumerState<ClipTab> createState() => _ClipTabState();
}

class _ClipTabState extends ConsumerState<ClipTab> {
  int _seconds = clipLengthsSeconds.first;

  /// Set once the user moves the slider; until then the default applies.
  int? _pickedStartMs;

  /// The mode the user chose. Null until then: Lyrics when there are lyrics.
  _ClipMode? _mode;

  /// The lyric range the user tapped. Until the user taps, the lines picked
  /// on the lyrics screen apply.
  LyricRange? _lyricPick;
  bool _lyricsTouched = false;

  /// Playback position when the tab opened, if this is the playing song.
  int? _playbackMs;

  /// The dominant colour of the cover, once known. Null is fine.
  Color? _dominant;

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
    final cover = shareCoverProvider(widget.track);
    if (cover != null) {
      unawaited(
        dominantColorOf(cover).then((c) {
          if (mounted && c != null) setState(() => _dominant = c);
        }),
      );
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

  /// The window of the lyric [range], or null when it cannot be clipped.
  ClipWindow? _rangeWindow(List<int> times, LyricRange range) =>
      lyricRangeWindow(timesMs: times, range: range, songMs: _songMs);

  /// The lyric range shown as picked: the user's tap, else the lines picked on
  /// the lyrics screen. The preselection falls back to its first line when
  /// the whole range is too long.
  LyricRange? _previewRange(List<LyricLine> lines, List<int> times) {
    if (_lyricsTouched) return _lyricPick;
    final picked = matchedLyricRange(lines, widget.lyricLines);
    if (picked == null) return null;
    if (_rangeWindow(times, picked) != null) return picked;
    final first = (first: picked.first, last: picked.first);
    return _rangeWindow(times, first) != null ? first : null;
  }

  /// A tap inside the range starts it over at that line. A tap outside extends
  /// the range to it, unless the clip would be too long.
  void _tapLine(int index, List<LyricLine> lines, List<int> times) {
    final current = _previewRange(lines, times);
    final LyricRange next;
    if (current == null || (index >= current.first && index <= current.last)) {
      next = (first: index, last: index);
    } else {
      next = (
        first: math.min(current.first, index),
        last: math.max(current.last, index),
      );
    }
    if (_rangeWindow(times, next) == null) {
      _notify('Clips can be up to 60 seconds');
      return;
    }
    setState(() {
      _lyricsTouched = true;
      _lyricPick = next;
    });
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
      final background = await renderBackground(
        context,
        track,
        dir,
        style: widget.style,
        dominant: _dominant,
      );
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
        style: clipTextStyleFor(widget.style, _dominant),
      );
      _stopProgress();
      if (!mounted) return;
      final opened = await shares.shareFile(
        path: path,
        mimeType: 'video/mp4',
        text: shareCaption(track),
        preferTelegram: false,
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
    final times = lineTimesMs(lines, offsetMs);

    final hasLyrics = lines.isNotEmpty;
    final mode = hasLyrics ? (_mode ?? _ClipMode.lyrics) : _ClipMode.time;

    final ClipWindow? window;
    LyricRange? range;
    var timeStartMs = 0;
    if (mode == _ClipMode.lyrics) {
      range = _previewRange(lines, times);
      window = range == null ? null : _rangeWindow(times, range);
    } else {
      final maxStart = _maxStartMs;
      final lineMs = selectedLineTimeMs(lines, widget.lyricLines, offsetMs);
      final defaultStart = defaultClipStartMs(
        selectedLineMs: lineMs == null ? null : clipLeadStartMs(lineMs),
        playbackMs: _playbackMs,
        maxStartMs: maxStart,
      );
      timeStartMs = (_pickedStartMs ?? defaultStart).clamp(0, maxStart);
      window = snapClipWindow(
        timesMs: times,
        startMs: timeStartMs,
        wantedMs: _clipMs,
        songMs: _songMs,
      );
    }

    final tt = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final maxStart = _maxStartMs;
    final sliderMax = maxStart > 0 ? maxStart / 1000.0 : 1.0;

    final String preview;
    if (mode == _ClipMode.time) {
      final shown = window == null
          ? const <ClipLyricLine>[]
          : clipLyricsFor(
              lines: lines,
              offsetMs: offsetMs,
              startMs: window.startMs,
              durationMs: window.durationMs,
            ).where((l) => l.text.trim().isNotEmpty).toList();
      if (lookup.isLoading && lyrics == null) {
        preview = 'Loading lyrics…';
      } else if (!hasLyrics) {
        preview = 'No synced lyrics for this song. The clip shows the cover and the progress bar.';
      } else if (shown.isEmpty) {
        preview = 'No lyrics in this part of the song.';
      } else {
        preview = '';
      }
    } else {
      preview = '';
    }

    final w = window;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasLyrics) ...[
          AppleSegmented<_ClipMode>(
            value: mode,
            options: const [
              (_ClipMode.lyrics, 'Lyrics'),
              (_ClipMode.time, 'Time'),
            ],
            onChanged: (m) {
              if (!_encoding) setState(() => _mode = m);
            },
          ),
          const SizedBox(height: 16),
        ],
        if (mode == _ClipMode.lyrics)
          _lyricPicker(lines: lines, times: times, range: range)
        else ...[
          AppleSegmented<int>(
            value: _seconds,
            options: [for (final s in clipLengthsSeconds) (s, '$s s')],
            onChanged: (s) {
              if (!_encoding) setState(() => _seconds = s);
            },
          ),
          const SizedBox(height: 16),
          Slider(
            value: (timeStartMs / 1000.0).clamp(0.0, sliderMax),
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
                : _windowLines(
                    lines: lines,
                    offsetMs: offsetMs,
                    window: w,
                    tt: tt,
                    scheme: scheme,
                  ),
          ),
        ],
        const SizedBox(height: 16),
        _summary(tt, scheme, w),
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
            onPressed: w == null
                ? null
                : () => _create(
                    startMs: w.startMs,
                    clipMs: w.durationMs,
                    lines: lines,
                    offsetMs: offsetMs,
                  ),
            icon: const Icon(Icons.movie_creation_outlined),
            label: const Text('Create clip'),
          ),
      ],
    );
  }

  /// The lines inside [window], centred, the first one bold.
  Widget _windowLines({
    required List<LyricLine> lines,
    required int offsetMs,
    required ClipWindow? window,
    required TextTheme tt,
    required ColorScheme scheme,
  }) {
    final shown = window == null
        ? const <ClipLyricLine>[]
        : clipLyricsFor(
            lines: lines,
            offsetMs: offsetMs,
            startMs: window.startMs,
            durationMs: window.durationMs,
          ).where((l) => l.text.trim().isNotEmpty).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < shown.length && i < 6; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(
              shown[i].text,
              textAlign: TextAlign.center,
              textDirection: hasArabicScript(shown[i].text)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              style: tt.titleMedium?.copyWith(
                fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w500,
                color: i == 0 ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }

  /// The synced lines as a list. Tap a line to pick it; another line extends
  /// the range; a tap inside the range starts it over.
  Widget _lyricPicker({
    required List<LyricLine> lines,
    required List<int> times,
    required LyricRange? range,
  }) {
    final tt = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final visible = [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].text.trim().isNotEmpty) i,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          range == null
              ? 'Tap a line to start the clip, then another to extend it.'
              : 'Tap another line to extend the clip. Tap a picked line to start over.',
          textAlign: TextAlign.center,
          style: tt.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Container(
          height: 260,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: visible.length,
            itemBuilder: (context, k) {
              final i = visible[k];
              final text = lines[i].text;
              final picked =
                  range != null && i >= range.first && i <= range.last;
              return InkWell(
                onTap: _encoding ? null : () => _tapLine(i, lines, times),
                child: Container(
                  color: picked ? scheme.primaryContainer : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(
                    text,
                    textDirection: hasArabicScript(text)
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    style: tt.bodyLarge?.copyWith(
                      fontWeight: picked ? FontWeight.w700 : FontWeight.w500,
                      color: picked
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The clip's start and end, and its length. Dashes when there is no clip.
  Widget _summary(TextTheme tt, ColorScheme scheme, ClipWindow? w) {
    final muted = tt.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    return Column(
      children: [
        Row(
          children: [
            Text('Range', style: tt.titleSmall),
            const Spacer(),
            Text(
              w == null
                  ? '–'
                  : '${clipClock(w.startMs)} – ${clipClock(w.endMs)}',
              style: muted,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Text('Length', style: tt.titleSmall),
            const Spacer(),
            Text(w == null ? '–' : clipClock(w.durationMs), style: muted),
          ],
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
