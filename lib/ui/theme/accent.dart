import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cover_palette.dart' show contrastRatio;

/// WCAG AA for normal text (and the 4.5:1 white-on-fill rule of the app).
const double kAccentMinRatio = 4.5;

/// Nudges [c]'s lightness (hue and saturation kept) to the tone nearest to it
/// at which [ink] reads on it at [kAccentMinRatio], and [background] too when
/// one is given. Returns the best tone tried when no lightness passes, so a
/// colour that cannot meet the ratio is still the closest one available.
Color fitLightness(Color c, {Color? background, Color ink = Colors.white}) {
  double score(Color x) {
    var s = contrastRatio(x, ink);
    if (background != null) s = math.min(s, contrastRatio(x, background));
    return s;
  }

  if (score(c) >= kAccentMinRatio) return c;
  final hsl = HSLColor.fromColor(c);
  var best = c;
  var bestScore = score(c);
  // Walk outwards from the original lightness, darker side first on ties.
  // Fine steps: on black the passing band is only a few thousandths of
  // lightness wide for some hues.
  for (var step = 1; step <= 1000; step++) {
    for (final l in [
      hsl.lightness - step * 0.001,
      hsl.lightness + step * 0.001,
    ]) {
      if (l < 0 || l > 1) continue;
      final candidate = hsl.withLightness(l).toColor();
      final s = score(candidate);
      if (s >= kAccentMinRatio) return candidate;
      if (s > bestScore) {
        best = candidate;
        bestScore = s;
      }
    }
  }
  return best;
}
