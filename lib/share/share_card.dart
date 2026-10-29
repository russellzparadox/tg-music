import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../lyrics/romanize.dart' show hasArabicScript;
import 'share_service.dart';

/// Most lyric lines a share card shows.
const int maxShareLyricLines = 4;

/// The two layouts of the share image.
enum ShareCardFormat {
  /// 1080 x 1920, the Instagram / WhatsApp status shape.
  story(1080, 1920, 'Story'),

  /// 1080 x 1080.
  square(1080, 1080, 'Square');

  const ShareCardFormat(this.width, this.height, this.label);

  final double width;
  final double height;
  final String label;

  double get aspect => width / height;
}

/// Trims the lyric lines, drops empty ones and keeps at most
/// [maxShareLyricLines] of them, in order.
List<String> normalizeLyricLines(Iterable<String> lines) {
  final out = <String>[];
  for (final line in lines) {
    final text = line.trim();
    if (text.isEmpty) continue;
    out.add(text);
    if (out.length == maxShareLyricLines) break;
  }
  return out;
}

/// The cover the card paints: the track's extracted cover file, else its
/// remote cover (YouTube). Null when the track has neither. Files are decoded
/// at card width, the same way the player covers are loaded.
ImageProvider? shareCoverProvider(Track track) {
  final path = track.coverPath;
  if (path != null && path.isNotEmpty) {
    return ResizeImage(FileImage(File(path)), width: 1080);
  }
  final url = track.coverUrl;
  if (url != null && url.isNotEmpty) return NetworkImage(url);
  return null;
}

/// The share image for [track]: blurred cover behind, the cover art, title,
/// artist and album, an optional lyric block, and the app link at the foot.
///
/// The widget is a fixed [ShareCardFormat] size in logical pixels, so the
/// same tree shows as a preview (scaled down) and renders to a 1:1 PNG via
/// [renderShareCard].
class ShareCard extends StatelessWidget {
  const ShareCard({
    super.key,
    required this.track,
    this.format = ShareCardFormat.story,
    this.lyricLines = const [],
  });

  final Track track;
  final ShareCardFormat format;

  /// Lines to show under the title. Normalised by [normalizeLyricLines].
  final List<String> lyricLines;

  static const _white = Colors.white;

  @override
  Widget build(BuildContext context) {
    final story = format == ShareCardFormat.story;
    final pad = story ? 88.0 : 72.0;
    final cover = story ? 720.0 : 400.0;
    final lines = normalizeLyricLines(lyricLines);
    final contentWidth = format.width - 2 * pad;
    final cover0 = shareCoverProvider(track);

    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: format.width,
        height: format.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _Backdrop(image: cover0),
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
              padding: EdgeInsets.fromLTRB(
                pad,
                story ? 150 : 72,
                pad,
                story ? 110 : 56,
              ),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      // Long titles and lyrics shrink the block rather than
                      // overflow the card.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: contentWidth,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Center(
                                child: _CoverArt(image: cover0, size: cover),
                              ),
                              SizedBox(height: story ? 64 : 36),
                              _line(
                                track.title,
                                TextStyle(
                                  color: _white,
                                  fontSize: story ? 84 : 60,
                                  fontWeight: FontWeight.w800,
                                  height: 1.1,
                                ),
                                maxLines: 2,
                              ),
                              SizedBox(height: story ? 12 : 8),
                              if (track.artist.trim().isNotEmpty)
                                _line(
                                  track.artist,
                                  TextStyle(
                                    color: _white.withValues(alpha: 0.9),
                                    fontSize: story ? 48 : 38,
                                    fontWeight: FontWeight.w600,
                                    height: 1.2,
                                  ),
                                  maxLines: 1,
                                ),
                              if (track.album.trim().isNotEmpty)
                                _line(
                                  track.album,
                                  TextStyle(
                                    color: _white.withValues(alpha: 0.65),
                                    fontSize: story ? 40 : 32,
                                    fontWeight: FontWeight.w500,
                                    height: 1.2,
                                  ),
                                  maxLines: 1,
                                ),
                              if (lines.isNotEmpty) ...[
                                SizedBox(height: story ? 80 : 40),
                                for (final line in lines)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      bottom: story ? 24 : 14,
                                    ),
                                    child: _line(
                                      line,
                                      TextStyle(
                                        color: _white,
                                        fontSize: story ? 58 : 42,
                                        fontWeight: FontWeight.w700,
                                        height: 1.3,
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _Footer(story: story, width: contentWidth),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One line of text. Its direction follows its own script, so a Persian or
  /// Arabic line reads right to left and hangs off the right edge.
  static Widget _line(String text, TextStyle style, {int? maxLines}) {
    final rtl = hasArabicScript(text);
    return Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      textAlign: TextAlign.start,
      style: style,
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.image});

  final ImageProvider? image;

  @override
  Widget build(BuildContext context) {
    final fallback = const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2C2A4A), Color(0xFF0E0E16)],
        ),
      ),
    );
    final provider = image;
    if (provider == null) return fallback;
    return ClipRect(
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
            image: provider,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback,
          ),
        ),
      ),
    );
  }
}

class _CoverArt extends StatelessWidget {
  const _CoverArt({required this.image, required this.size});

  final ImageProvider? image;
  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.06);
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
    final provider = image;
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
        child: provider == null
            ? placeholder
            : Image(
                image: provider,
                fit: BoxFit.cover,
                width: size,
                height: size,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.story, required this.width});

  final bool story;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'TG Music',
            style: TextStyle(
              color: Colors.white,
              fontSize: story ? 40 : 32,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              appShareUrl,
              maxLines: 1,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: story ? 30 : 26,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints [ShareCard] off screen to a PNG in [directory] and returns the file.
///
/// The card is laid into the root [Overlay] far left of the screen, so it is
/// never seen, then captured with [RenderRepaintBoundary.toImage] at its own
/// pixel size. Throws when the card cannot be painted or written.
Future<File> renderShareCard({
  required BuildContext context,
  required Track track,
  required ShareCardFormat format,
  required Directory directory,
  List<String> lyricLines = const [],
}) async {
  // Read before the first await: the context is not used across the gap.
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final provider = shareCoverProvider(track);
  if (provider != null) {
    // Decode the cover first, so the first painted frame already has it. A
    // cover that cannot load falls back to the placeholder.
    try {
      await precacheImage(
        provider,
        context,
      ).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  if (overlay == null) throw StateError('No overlay to paint the share card');

  final boundaryKey = GlobalKey();
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -(format.width + 4000),
      top: 0,
      child: IgnorePointer(
        child: RepaintBoundary(
          key: boundaryKey,
          child: ShareCard(
            track: track,
            format: format,
            lyricLines: lyricLines,
          ),
        ),
      ),
    ),
  );

  overlay.insert(entry);
  try {
    // Two frames: the layout and paint, then any image that resolved late.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || boundary.debugNeedsPaint) {
      throw StateError('The share card did not paint');
    }
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('The share card has no pixels');
      final safeId = track.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final file = File(
        p.join(directory.path, 'share_card_${format.name}_$safeId.png'),
      );
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return file;
    } finally {
      image.dispose();
    }
  } finally {
    entry.remove();
  }
}
