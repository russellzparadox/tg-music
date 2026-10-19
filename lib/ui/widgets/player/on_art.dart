import 'package:flutter/material.dart';

import '../../theme/apple_style.dart';
import '../../theme/oneui_style.dart';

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

/// The foreground colours of the player screens in the current style: white
/// at Apple Music's opacities over the dark art background ([OnArt]), or the
/// Material colour roles over the themed player background. The layout is
/// shared; only these inks and the control surfaces differ.
@immutable
class PlayerInk {
  const PlayerInk({
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.track,
    required this.bar,
    required this.fill,
  });

  /// Apple style: white on the art.
  static const PlayerInk onArt = PlayerInk(
    primary: OnArt.primary,
    secondary: OnArt.secondary,
    tertiary: OnArt.tertiary,
    track: OnArt.track,
    bar: OnArt.bar,
    fill: OnArt.fill,
  );

  /// Material style: the colour roles of [scheme].
  factory PlayerInk.fromScheme(ColorScheme scheme) => PlayerInk(
    primary: scheme.onSurface,
    secondary: scheme.onSurfaceVariant,
    // Dimmed lyric lines are large text: 3:1 needs a stronger ink on a light
    // background than on a dark one.
    tertiary: scheme.onSurfaceVariant.withValues(
      alpha: scheme.brightness == Brightness.light ? 0.68 : 0.5,
    ),
    track: scheme.onSurface.withValues(alpha: 0.2),
    bar: scheme.onSurface.withValues(alpha: 0.7),
    fill: scheme.secondaryContainer,
  );

  /// White over the art in the Apple and One UI styles (both dark players).
  static PlayerInk of(BuildContext context) =>
      context.isApple || context.isOneUi
      ? onArt
      : PlayerInk.fromScheme(Theme.of(context).colorScheme);

  final Color primary;
  final Color secondary;
  final Color tertiary;
  final Color track;
  final Color bar;
  final Color fill;
}
