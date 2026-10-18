import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/apple_style.dart';
import 'package:tg_music/ui/widgets/glass/effects_scope.dart';
import 'package:tg_music/ui/widgets/glass/liquid_glass.dart';
import 'package:tg_music/ui/widgets/player/on_art.dart';

double _lum(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

/// WCAG contrast of [fg] (blended over [bg] when translucent) on [bg].
double _contrast(Color fg, Color bg) {
  final over = Color.alphaBlend(fg, bg);
  final a = _lum(over), b = _lum(bg);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  group('Apple light tokens meet WCAG AA', () {
    const t = AppleTokens.light;
    const white = Color(0xFFFFFFFF);
    const grouped = Color(0xFFF2F2F7);
    const gray5 = Color(0xFFE5E5EA);

    test('text on every light surface is at least 4.5:1', () {
      for (final bg in [t.background, grouped, t.groupedCell]) {
        expect(_contrast(t.label, bg), greaterThanOrEqualTo(4.5));
        expect(_contrast(t.secondaryLabel, bg), greaterThanOrEqualTo(4.5));
        expect(_contrast(t.accent, bg), greaterThanOrEqualTo(4.5));
      }
      expect(_contrast(t.secondaryLabel, gray5), greaterThanOrEqualTo(4.5));
    });

    test('white on the accent and on the error colour is 4.5:1', () {
      expect(_contrast(white, t.accent), greaterThanOrEqualTo(4.5));
      final scheme = AppTheme.buildApple(Brightness.light).colorScheme;
      expect(
        _contrast(scheme.onError, scheme.error),
        greaterThanOrEqualTo(4.5),
      );
      expect(_contrast(scheme.error, white), greaterThanOrEqualTo(4.5));
    });

    test('glyphs and grabbers (tertiary label) are at least 3:1', () {
      expect(_contrast(t.tertiaryLabel, white), greaterThanOrEqualTo(3.0));
    });
  });

  group('Material chips carry their own label colour', () {
    for (final b in Brightness.values) {
      test(
        '${b.name}: every chip label state resolves to a readable colour',
        () {
          final theme = AppTheme.build(AppTheme.fallbackScheme(b));
          final scheme = theme.colorScheme;
          final color = theme.chipTheme.labelStyle?.color;
          // A null colour renders white in the chip, invisible on light.
          expect(color, isNotNull);
          final resolve = WidgetStateProperty.resolveAs<Color?>(color, {});
          final selected = WidgetStateProperty.resolveAs<Color?>(color, {
            WidgetState.selected,
          });
          expect(
            _contrast(resolve!, scheme.surface),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            _contrast(selected!, scheme.secondaryContainer),
            greaterThanOrEqualTo(4.5),
          );
        },
      );
    }
  });

  testWidgets('reduced glass is opaque, so the page does not show through', (
    tester,
  ) async {
    for (final theme in [
      AppTheme.buildApple(Brightness.light),
      AppTheme.buildApple(Brightness.dark),
    ]) {
      for (final level in [EffectsLevel.reduced, EffectsLevel.off]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: EffectsScope(
              level: level,
              child: const LiquidGlass(child: SizedBox(width: 80, height: 40)),
            ),
          ),
        );
        // The first box paints the fill; a BoxDecoration with a gradient
        // would ignore its colour, so the fill must not carry one.
        final fill = tester
            .widgetList<DecoratedBox>(
              find.descendant(
                of: find.byType(LiquidGlass),
                matching: find.byType(DecoratedBox),
              ),
            )
            .map((d) => d.decoration)
            .whereType<BoxDecoration>()
            .firstWhere((d) => d.gradient == null && d.color != null);
        expect(fill.color!.a, 1.0, reason: '${theme.brightness} ${level.name}');
      }
    }
  });

  test('player ink stays legible on the light Material player', () {
    final scheme = AppTheme.fallbackScheme(Brightness.light);
    final ink = PlayerInk.fromScheme(scheme);
    expect(_contrast(ink.primary, scheme.surface), greaterThanOrEqualTo(4.5));
    expect(_contrast(ink.secondary, scheme.surface), greaterThanOrEqualTo(4.5));
    // Dimmed lyric lines are 32 px: large text, 3:1.
    expect(_contrast(ink.tertiary, scheme.surface), greaterThanOrEqualTo(3.0));
  });
}
