import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/cover_palette.dart';

void main() {
  final dark = AppTheme.fallbackScheme(Brightness.dark);
  final light = AppTheme.fallbackScheme(Brightness.light);

  test('toBlack turns dark surfaces black and keeps accents', () {
    final black = AppTheme.toBlack(dark);
    expect(black.surface, Colors.black);
    expect(black.surfaceDim, Colors.black);
    expect(black.surfaceContainerLowest, Colors.black);
    expect(black.surfaceContainerLow, const Color(0xFF0B0B0B));
    expect(black.surfaceContainerHighest, const Color(0xFF222222));
    expect(black.primary, dark.primary);
    expect(black.secondary, dark.secondary);
    expect(black.primaryContainer, dark.primaryContainer);
    expect(black.onSurface, dark.onSurface);
    expect(
      contrastRatio(black.onSurface, black.surface),
      greaterThanOrEqualTo(7),
    );
  });

  test('toBlack leaves a light scheme unchanged', () {
    expect(identical(AppTheme.toBlack(light), light), isTrue);
  });

  test('scaffold background follows the black surface', () {
    final theme = AppTheme.build(AppTheme.toBlack(dark));
    expect(theme.scaffoldBackgroundColor, Colors.black);
  });
}
