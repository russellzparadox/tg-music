import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import '../lyrics/romanize.dart' show hasArabicScript;
import 'share_service.dart';
import 'share_style.dart';

/// Most lyric lines a share card shows.
const int maxShareLyricLines = 8;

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

/// Font size of one lyric line. It steps down as the card gets more lines,
/// so the block stays readable; [ShareCard] still scales the block down when
/// long lines wrap past the card.
double lyricFontSize({
  required ShareCardFormat format,
  required int lineCount,
  required bool big,
}) {
  final story = format == ShareCardFormat.story;
  final base = big ? (story ? 96.0 : 72.0) : (story ? 58.0 : 42.0);
  if (lineCount <= 4) return base;
  if (lineCount <= 6) return base * 0.8;
  return base * 0.66;
}

/// The cover the card paints: the track's extracted cover file, else its
/// remote cover (YouTube). Null when the track has neither. Files are decoded
/// at card width, the same way the player covers are loaded.
ImageProvider? shareCoverProvider(Track track) =>
    shareCoverFor(path: track.coverPath, url: track.coverUrl);

/// [shareCoverProvider] for a cover file [path] or remote [url].
ImageProvider? shareCoverFor({String? path, String? url}) {
  if (path != null && path.isNotEmpty) {
    return ResizeImage(FileImage(File(path)), width: 1080);
  }
  if (url != null && url.isNotEmpty) return NetworkImage(url);
  return null;
}

/// Key for [shareDominantProvider]: the cover file path and remote URL.
typedef ShareCoverKey = ({String? path, String? url});

/// The cover's dominant colour, or null while it loads or when there is no
/// cover. Shared by the share sheet preview and the renderer.
final shareDominantProvider = FutureProvider.autoDispose
    .family<Color?, ShareCoverKey>((ref, key) async {
      final provider = shareCoverFor(path: key.path, url: key.url);
      if (provider == null) return null;
      return dominantColorOf(provider);
    });

/// The [ShareCoverKey] of [track].
ShareCoverKey shareCoverKeyOf(Track track) =>
    (path: track.coverPath, url: track.coverUrl);

/// The share image for [track] in [style]: its background, the cover art,
/// title, artist and album, an optional lyric block, and the app link at the
/// foot.
///
/// The widget is a fixed [ShareCardFormat] size in logical pixels, so the
/// same tree shows as a preview (scaled down) and renders to a 1:1 PNG via
/// [renderShareCard]. [dominant] is the cover's dominant colour (see
/// [shareDominantProvider]); without it the styles use their fallbacks.
class ShareCard extends StatelessWidget {
  const ShareCard({
    super.key,
    required this.track,
    this.format = ShareCardFormat.story,
    this.lyricLines = const [],
    this.style = ShareStyle.classic,
    this.dominant,
  });

  final Track track;
  final ShareCardFormat format;

  /// Lines to show under the title. Normalised by [normalizeLyricLines].
  final List<String> lyricLines;

  final ShareStyle style;

  /// The cover's dominant colour, when known.
  final Color? dominant;

  @override
  Widget build(BuildContext context) {
    final story = format == ShareCardFormat.story;
    final pad = story ? 88.0 : 72.0;
    final lines = normalizeLyricLines(lyricLines);
    final contentWidth = format.width - 2 * pad;
    final cover0 = shareCoverProvider(track);
    final ink = style.textColor(dominant);
    final dim = style.dimTextColor(dominant);
    final align = style.lyricAlign;
    final big = style == ShareStyle.bigLyrics;

    final header = _Header(
      style: style,
      story: story,
      lineCount: lines.length,
      title: track.title,
      artist: track.artist.trim(),
      album: track.album.trim(),
      cover: cover0,
      ink: ink,
      dim: dim,
      holeColor: style.backgroundColor(dominant),
    );
    final lyrics = _LyricBlock(
      lines: lines,
      fontSize: lyricFontSize(
        format: format,
        lineCount: lines.length,
        big: big,
      ),
      align: align,
      ink: ink,
    );

    final Widget body;
    if (big) {
      // The lyrics take the space the header leaves, scaled down to fit.
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          if (lines.isNotEmpty) ...[
            SizedBox(height: story ? 72 : 40),
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.topLeft,
                  child: SizedBox(width: contentWidth, child: lyrics),
                ),
              ),
            ),
          ] else
            const Spacer(),
        ],
      );
    } else {
      // The header and lyrics are centred as one block. A long title or many
      // lyric lines shrink the block rather than overflow the card.
      body = Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: contentWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: align == TextAlign.center
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                header,
                if (lines.isNotEmpty) ...[
                  SizedBox(height: story ? 80 : 40),
                  lyrics,
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: format.width,
        height: format.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ShareStyleBackground(
              style: style,
              cover: cover0,
              dominant: dominant,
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
                  Expanded(child: body),
                  _Footer(
                    story: story,
                    width: contentWidth,
                    ink: ink,
                    dim: dim,
                    align: align,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The cover and the track text, laid out per style.
class _Header extends StatelessWidget {
  const _Header({
    required this.style,
    required this.story,
    required this.lineCount,
    required this.title,
    required this.artist,
    required this.album,
    required this.cover,
    required this.ink,
    required this.dim,
    required this.holeColor,
  });

  final ShareStyle style;
  final bool story;
  final int lineCount;
  final String title;
  final String artist;
  final String album;
  final ImageProvider? cover;
  final Color ink;
  final Color dim;
  final Color holeColor;

  @override
  Widget build(BuildContext context) {
    final align = style.lyricAlign;
    final centred = align == TextAlign.center;
    // Covers shrink when there are many lyric lines to fit under them.
    final many = lineCount > 4;

    final double titleSize;
    final double artistSize;
    final double albumSize;
    switch (style) {
      case ShareStyle.minimal:
        titleSize = story ? 104 : 76;
        artistSize = story ? 52 : 38;
        albumSize = story ? 42 : 32;
      case ShareStyle.bigLyrics:
        titleSize = story ? 64 : 46;
        artistSize = story ? 44 : 34;
        albumSize = story ? 36 : 28;
      default:
        titleSize = story ? 84 : 60;
        artistSize = story ? 48 : 38;
        albumSize = story ? 40 : 32;
    }

    final texts = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: centred
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        _line(
          title,
          TextStyle(
            color: ink,
            fontSize: titleSize,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
          align: align,
          maxLines: style == ShareStyle.minimal ? 3 : 2,
        ),
        SizedBox(height: story ? 12 : 8),
        if (artist.isNotEmpty)
          _line(
            artist,
            TextStyle(
              color: ink.withValues(alpha: 0.9),
              fontSize: artistSize,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
            align: align,
            maxLines: 1,
          ),
        if (album.isNotEmpty)
          _line(
            album,
            TextStyle(
              color: dim,
              fontSize: albumSize,
              fontWeight: FontWeight.w500,
              height: 1.2,
            ),
            align: align,
            maxLines: 1,
          ),
      ],
    );

    switch (style) {
      case ShareStyle.minimal:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CoverArt(image: cover, size: story ? 260 : 200, radius: 0.06),
            SizedBox(height: story ? 56 : 32),
            texts,
          ],
        );
      case ShareStyle.vinyl:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _Record(
              image: cover,
              size: story ? 720 : 520,
              holeColor: holeColor,
            ),
            SizedBox(height: story ? 64 : 36),
            texts,
          ],
        );
      case ShareStyle.polaroid:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _Polaroid(image: cover, size: story ? 640 : 440),
            SizedBox(height: story ? 64 : 40),
            texts,
          ],
        );
      case ShareStyle.bigLyrics:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _CoverArt(image: cover, size: story ? 190 : 140, radius: 0.06),
            SizedBox(width: story ? 36 : 28),
            Expanded(child: texts),
          ],
        );
      case ShareStyle.classic:
      case ShareStyle.gradient:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: _CoverArt(
                image: cover,
                size: story ? (many ? 560 : 720) : (many ? 240 : 400),
                radius: 0.06,
                shadow: true,
              ),
            ),
            SizedBox(height: story ? 64 : 36),
            texts,
          ],
        );
    }
  }
}

/// The lyric lines, one text block each.
class _LyricBlock extends StatelessWidget {
  const _LyricBlock({
    required this.lines,
    required this.fontSize,
    required this.align,
    required this.ink,
  });

  final List<String> lines;
  final double fontSize;
  final TextAlign align;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final centred = align == TextAlign.center;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: centred
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: EdgeInsets.only(bottom: fontSize * 0.4),
            child: _line(
              line,
              TextStyle(
                color: ink,
                fontSize: fontSize,
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
              align: align,
            ),
          ),
      ],
    );
  }
}

/// One line of text. Its direction follows its own script, so a Persian or
/// Arabic line reads right to left and hangs off the right edge.
Widget _line(
  String text,
  TextStyle style, {
  int? maxLines,
  TextAlign align = TextAlign.start,
}) {
  final rtl = hasArabicScript(text);
  return Text(
    text,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
    textAlign: align,
    style: style,
  );
}

/// The cover as a round record with a centre hole.
class _Record extends StatelessWidget {
  const _Record({
    required this.image,
    required this.size,
    required this.holeColor,
  });

  final ImageProvider? image;
  final double size;
  final Color holeColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF0B0B0B),
              boxShadow: [
                BoxShadow(
                  color: Color(0x88000000),
                  blurRadius: 60,
                  offset: Offset(0, 24),
                ),
              ],
            ),
            child: SizedBox.square(dimension: size),
          ),
          ClipOval(
            child: _CoverImage(image: image, size: size * 0.92, radius: 0),
          ),
          for (final ring in const [0.72, 0.84])
            IgnorePointer(
              child: Container(
                width: size * ring,
                height: size * ring,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0x33000000), width: 2),
                ),
              ),
            ),
          Container(
            width: size * 0.14,
            height: size * 0.14,
            decoration: BoxDecoration(shape: BoxShape.circle, color: holeColor),
          ),
        ],
      ),
    );
  }
}

/// The cover in a white instant-photo frame, slightly tilted.
class _Polaroid extends StatelessWidget {
  const _Polaroid({required this.image, required this.size});

  final ImageProvider? image;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: -0.03,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          size * 0.06,
          size * 0.06,
          size * 0.06,
          size * 0.22,
        ),
        decoration: const BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Color(0x44000000),
              blurRadius: 40,
              offset: Offset(0, 18),
            ),
          ],
        ),
        child: _CoverImage(image: image, size: size, radius: 0),
      ),
    );
  }
}

class _CoverArt extends StatelessWidget {
  const _CoverArt({
    required this.image,
    required this.size,
    required this.radius,
    this.shadow = false,
  });

  final ImageProvider? image;
  final double size;

  /// Corner radius as a fraction of [size].
  final double radius;

  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final art = _CoverImage(image: image, size: size, radius: radius);
    if (!shadow) return art;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * radius),
        boxShadow: const [
          BoxShadow(
            color: Color(0x88000000),
            blurRadius: 60,
            offset: Offset(0, 24),
          ),
        ],
      ),
      child: art,
    );
  }
}

/// A square cover with a rounded corner, or a note placeholder.
class _CoverImage extends StatelessWidget {
  const _CoverImage({
    required this.image,
    required this.size,
    required this.radius,
  });

  final ImageProvider? image;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: const Color(0x33808080),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: size * 0.4,
          color: Colors.white70,
        ),
      ),
    );
    final provider = image;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * radius),
      child: SizedBox.square(
        dimension: size,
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
  const _Footer({
    required this.story,
    required this.width,
    required this.ink,
    required this.dim,
    required this.align,
  });

  final bool story;
  final double width;
  final Color ink;
  final Color dim;
  final TextAlign align;

  @override
  Widget build(BuildContext context) {
    final centred = align == TextAlign.center;
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: centred
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Text(
            'TG Music',
            style: TextStyle(
              color: ink,
              fontSize: story ? 40 : 32,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: centred ? Alignment.center : Alignment.centerLeft,
            child: Text(
              appShareUrl,
              maxLines: 1,
              style: TextStyle(
                color: dim,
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
  ShareStyle style = ShareStyle.classic,
}) async {
  // Read before the first await: the context is not used across the gap.
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final provider = shareCoverProvider(track);
  Color? dominant;
  if (provider != null) {
    // Decode the cover first, so the first painted frame already has it. A
    // cover that cannot load falls back to the placeholder.
    try {
      await precacheImage(
        provider,
        context,
      ).timeout(const Duration(seconds: 8));
    } catch (_) {}
    dominant = await dominantColorOf(provider);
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
            style: style,
            dominant: dominant,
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
