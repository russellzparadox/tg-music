import 'package:flutter/painting.dart' show Color;

/// Foreground colours of the Apple Music style player (Now Playing, Lyrics,
/// queue).
///
/// Everything here is drawn over the art-tinted, darkened player background,
/// so the foreground is white whatever the app brightness; the colours below
/// are white at the opacities Apple Music uses.
class OnArt {
  const OnArt._();

  static const Color primary = Color(0xFFFFFFFF);

  /// Secondary text (artist, times): white at 60 %.
  static const Color secondary = Color(0x99FFFFFF);

  /// Dimmed lyric lines and quiet glyphs: white at 35 %.
  static const Color tertiary = Color(0x59FFFFFF);

  /// Unfilled scrubber track: white at 25 %.
  static const Color track = Color(0x40FFFFFF);

  /// Filled scrubber track: white at 70 %.
  static const Color bar = Color(0xB3FFFFFF);

  /// Translucent button / chip fill: white at 15 %.
  static const Color fill = Color(0x26FFFFFF);
}
