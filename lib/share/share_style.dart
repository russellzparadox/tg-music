import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/theme/cover_palette.dart' show contrastRatio, relativeLuminance;

/// The looks a share card can take.
enum ShareStyle {
  /// Today's card: the cover blurred behind, the cover art in front.
  classic('Classic'),

  /// A solid background from the cover, a small cover and big left-aligned
  /// text.
  minimal('Minimal'),

  /// The cover cut into a round record with a centre hole.
  vinyl('Vinyl'),

  /// A two-colour gradient from the cover's dominant colour, no blur.
  gradient('Gradient'),

  /// A white framed photo on a light paper background, caption in dark ink.
  polaroid('Polaroid'),

  /// The lyrics fill the card and the cover is tiny in a corner.
  bigLyrics('Lyrics');

  const ShareStyle(this.label);

  final String label;

  /// Whether the cover is painted blurred behind the card.
  bool get blursCover => this == classic;

  /// The solid colour of the background, or the start of the gradient. The
  /// blurred classic background has no colour of its own, so it gets the dark
  /// base it is scrimmed over.
  Color backgroundColor(Color? dominant) => switch (this) {
    ShareStyle.classic => _classicBase,
    ShareStyle.minimal =>
      _lightBackground(dominant)
          ? _tone(_seed(dominant), 0.9, maxSaturation: 0.5)
          : _tone(_seed(dominant), 0.12),
    ShareStyle.vinyl => _tone(_seed(dominant), 0.08),
    ShareStyle.gradient => _whiteSafe(_seed(dominant), 0.34),
    ShareStyle.polaroid => _paper,
    ShareStyle.bigLyrics => _tone(_seed(dominant), 0.1),
  };

  /// The main text colour on this style's background.
  Color textColor(Color? dominant) =>
      _lightBackground(dominant) ? _ink : Colors.white;

  /// The secondary text colour (artist, album, footer URL).
  Color dimTextColor(Color? dominant) => _lightBackground(dominant)
      ? _inkDim
      : Colors.white.withValues(alpha: 0.7);

  /// How the text blocks and the lyric lines align.
  TextAlign get lyricAlign => switch (this) {
    ShareStyle.vinyl || ShareStyle.polaroid => TextAlign.center,
    _ => TextAlign.start,
  };

  bool _lightBackground(Color? dominant) =>
      this == ShareStyle.polaroid ||
      (this == ShareStyle.minimal &&
          dominant != null &&
          relativeLuminance(dominant) > 0.45);
}

const Color _classicBase = Color(0xFF0E0E16);
const Color _fallbackSeed = Color(0xFF2C2A4A);
const Color _paper = Color(0xFFF4F0E6);
const Color _ink = Color(0xFF1C1A17);
const Color _inkDim = Color(0xFF5C5750);

Color _seed(Color? dominant) => dominant ?? _fallbackSeed;

/// [c] at a fixed [lightness], with its saturation capped so pale and dark
/// tones stay believable.
Color _tone(Color c, double lightness, {double maxSaturation = 0.7}) {
  final hsl = HSLColor.fromColor(c);
  return hsl
      .withLightness(lightness)
      .withSaturation(math.min(hsl.saturation, maxSaturation))
      .toColor();
}

/// [c] at the lightest lightness up to [top] that keeps 4.5:1 with white
/// text, so bright covers still give readable gradients.
Color _whiteSafe(Color c, double top) {
  for (var l = top; l > 0.05; l -= 0.02) {
    final tone = _tone(c, l);
    if (contrastRatio(Colors.white, tone) >= 4.5) return tone;
  }
  return _tone(c, 0.05);
}

/// [c] with its hue turned by [degrees].
Color _hueShift(Color c, double degrees) {
  final hsl = HSLColor.fromColor(c);
  return hsl.withHue((hsl.hue + degrees) % 360).toColor();
}

/// The style the share sheet opens with: the last one chosen this session.
/// Lives as long as the app's [ProviderScope], never saved to disk.
class LastShareStyle extends Notifier<ShareStyle> {
  @override
  ShareStyle build() => ShareStyle.classic;

  void choose(ShareStyle style) => state = style;
}

final lastShareStyleProvider = NotifierProvider<LastShareStyle, ShareStyle>(
  LastShareStyle.new,
);

/// Paints the background of [style] at any size: the blurred [cover] for
/// classic, a solid or gradient fill from [dominant] for the rest.
class ShareStyleBackground extends StatelessWidget {
  const ShareStyleBackground({
    super.key,
    required this.style,
    required this.cover,
    this.dominant,
  });

  final ShareStyle style;
  final ImageProvider? cover;
  final Color? dominant;

  @override
  Widget build(BuildContext context) {
    final seed = _seed(dominant);
    return switch (style) {
      ShareStyle.classic => Stack(
        fit: StackFit.expand,
        children: [
          _BlurredCover(image: cover),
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
        ],
      ),
      ShareStyle.gradient => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              style.backgroundColor(dominant),
              _tone(_hueShift(seed, 35), 0.14),
            ],
          ),
        ),
      ),
      ShareStyle.bigLyrics => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [style.backgroundColor(dominant), _tone(seed, 0.04)],
          ),
        ),
      ),
      _ => ColoredBox(color: style.backgroundColor(dominant)),
    };
  }
}

class _BlurredCover extends StatelessWidget {
  const _BlurredCover({required this.image});

  final ImageProvider? image;

  @override
  Widget build(BuildContext context) {
    const fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_fallbackSeed, _classicBase],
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

/// The most common colour in [rgba] (four bytes a pixel, as from
/// [ui.Image.toByteData] in raw RGBA), favouring saturated colours. Pixels
/// that are mostly transparent are ignored. Null when none is opaque.
Color? dominantColorFromRgba(Uint8List rgba) {
  const bins = 4096; // 4 bits a channel
  final counts = List<int>.filled(bins, 0);
  final sumR = List<int>.filled(bins, 0);
  final sumG = List<int>.filled(bins, 0);
  final sumB = List<int>.filled(bins, 0);
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final r = rgba[i];
    final g = rgba[i + 1];
    final b = rgba[i + 2];
    final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    counts[key]++;
    sumR[key] += r;
    sumG[key] += g;
    sumB[key] += b;
  }

  var best = -1;
  var bestScore = -1.0;
  for (var k = 0; k < bins; k++) {
    final n = counts[k];
    if (n == 0) continue;
    final mean = Color.fromARGB(255, sumR[k] ~/ n, sumG[k] ~/ n, sumB[k] ~/ n);
    final score = n * (0.3 + HSLColor.fromColor(mean).saturation);
    if (score > bestScore) {
      best = k;
      bestScore = score;
    }
  }
  if (best < 0) return null;
  final n = counts[best];
  return Color.fromARGB(255, sumR[best] ~/ n, sumG[best] ~/ n, sumB[best] ~/ n);
}

/// The dominant colour of [provider], decoded at 32 pixels wide. Null when
/// the image cannot load or takes longer than a few seconds.
Future<Color?> dominantColorOf(ImageProvider provider) async {
  try {
    final source = provider is ResizeImage ? provider.imageProvider : provider;
    final image = await _resolve(ResizeImage(source, width: 32))
        .timeout(const Duration(seconds: 6));
    if (image == null) return null;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      return dominantColorFromRgba(data.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  } catch (_) {
    return null;
  }
}

Future<ui.Image?> _resolve(ImageProvider provider) {
  final completer = Completer<ui.Image?>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      if (!completer.isCompleted) completer.complete(info.image.clone());
    },
    onError: (_, _) {
      stream.removeListener(listener);
      if (!completer.isCompleted) completer.complete(null);
    },
  );
  stream.addListener(listener);
  return completer.future;
}
