import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Scrim over the blurred cover on Now Playing. High enough that `onSurface`
/// keeps 4.5:1 and `onSurfaceVariant` keeps 3:1 over any cover pixel (tested
/// in `test/ui/player_background_test.dart`).
const double kBlurScrimAlpha = 0.78;

/// Key for [coverSchemeProvider]: one cover file analyzed for one brightness.
typedef CoverSchemeKey = ({String path, Brightness brightness});

/// Analyzed schemes, kept for the app's lifetime so a cover is decoded and
/// quantized once even though the provider is auto-disposed between tracks.
final Map<CoverSchemeKey, ColorScheme?> _coverSchemeCache = {};

/// Color scheme extracted from an album cover (vibrant variant), or null when
/// the file is missing or cannot be decoded.
final coverSchemeProvider = FutureProvider.autoDispose
    .family<ColorScheme?, CoverSchemeKey>((ref, key) async {
      if (_coverSchemeCache.containsKey(key)) return _coverSchemeCache[key];
      ColorScheme? scheme;
      try {
        final file = File(key.path);
        if (await file.exists()) {
          scheme = await ColorScheme.fromImageProvider(
            // A small decode is enough for quantizing and keeps this cheap.
            provider: ResizeImage(FileImage(file), width: 112, height: 112),
            brightness: key.brightness,
            dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
          );
        }
      } catch (_) {
        scheme = null;
      }
      _coverSchemeCache[key] = scheme;
      return scheme;
    });

/// WCAG 2.x relative luminance of an opaque color.
double relativeLuminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG contrast ratio between two opaque colors, from 1 to 21.
double contrastRatio(Color a, Color b) {
  final la = relativeLuminance(a);
  final lb = relativeLuminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}
