import 'package:flutter/material.dart';

import 'oneui_style.dart';

/// Design tokens for the Apple Music style (Settings > Appearance > Style).
/// Present as a [ThemeExtension] only on themes built by
/// `AppTheme.buildApple`, so widgets can branch with [AppleStyleContext.isApple]
/// and read the iOS-like colours with [AppleStyleContext.apple]. Literal colours
/// are allowed here because this is the theme definition. Modelled on the iOS
/// system palette; no Apple fonts or assets are bundled.
@immutable
class AppleTokens extends ThemeExtension<AppleTokens> {
  const AppleTokens({
    required this.brightness,
    required this.accent,
    required this.background,
    required this.groupedBackground,
    required this.groupedCell,
    required this.elevated,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.separator,
    required this.fill,
    required this.secondaryFill,
    required this.barMaterial,
  });

  final Brightness brightness;

  /// Apple Music's red tint (#D0132D light, #FC3C44 dark).
  final Color accent;

  /// systemBackground: white / black.
  final Color background;

  /// systemGroupedBackground: #F2F2F7 / black.
  final Color groupedBackground;

  /// secondarySystemGroupedBackground (inset-grouped cell): white / #1C1C1E.
  final Color groupedCell;

  /// Sheets and elevated surfaces: white / #2C2C2E.
  final Color elevated;

  final Color label;

  /// secondaryLabel: #3C3C43 @ 78% (iOS: 60%) / #EBEBF5 @ 60%.
  final Color secondaryLabel;

  /// tertiaryLabel: #3C3C43 @ 55% (iOS: 30%) / #EBEBF5 @ 30%.
  final Color tertiaryLabel;

  /// Hairline separator: #3C3C43 @ 29% / #545458 @ 60%.
  final Color separator;

  /// systemFill-ish chip / search field fill.
  final Color fill;
  final Color secondaryFill;

  /// Translucent bar colour drawn over a backdrop blur (tab bar, mini player,
  /// collapsed navigation bar).
  final Color barMaterial;

  bool get isDark => brightness == Brightness.dark;

  /// Tokens for the shared layouts in the Material style: the same roles, read
  /// from the Material [scheme] (dynamic colour included), so a layout written
  /// against [AppleTokens] shows Material colours.
  factory AppleTokens.fromScheme(ColorScheme scheme) => AppleTokens(
    brightness: scheme.brightness,
    accent: scheme.primary,
    background: scheme.surface,
    groupedBackground: scheme.surface,
    groupedCell: scheme.surfaceContainerLow,
    elevated: scheme.surfaceContainerHigh,
    label: scheme.onSurface,
    secondaryLabel: scheme.onSurfaceVariant,
    tertiaryLabel: scheme.onSurfaceVariant.withValues(alpha: 0.6),
    separator: scheme.outlineVariant,
    fill: scheme.surfaceContainerHighest,
    secondaryFill: scheme.surfaceContainerHigh,
    barMaterial: scheme.surfaceContainer,
  );

  /// Standard radii and metrics.
  static const double cellRadius = 10;
  static const double artRadius = 6;
  static const double largeArtRadius = 10;
  static const double sheetRadius = 12;
  static const double edge = 16;
  static const double rowHeight = 56;
  static const double barBlur = 30;

  // The light palette departs from iOS where iOS misses WCAG AA on white:
  // the accent is #D0132D (white on it, and it on white or the grouped grey,
  // are both at least 4.5:1; #FA2D48 is 3.8:1), secondaryLabel is 78 % instead
  // of 60 % (4.5:1 on every light surface) and tertiaryLabel 55 % instead of
  // 30 % (3:1, so glyphs and grabbers stay visible).
  static const light = AppleTokens(
    brightness: Brightness.light,
    accent: Color(0xFFD0132D),
    background: Color(0xFFFFFFFF),
    groupedBackground: Color(0xFFF2F2F7),
    groupedCell: Color(0xFFFFFFFF),
    elevated: Color(0xFFFFFFFF),
    label: Color(0xFF000000),
    secondaryLabel: Color(0xC73C3C43),
    tertiaryLabel: Color(0x8C3C3C43),
    separator: Color(0x4A3C3C43),
    fill: Color(0x1F767680),
    secondaryFill: Color(0x14767680),
    barMaterial: Color(0xCCF9F9F9),
  );

  static const dark = AppleTokens(
    brightness: Brightness.dark,
    accent: Color(0xFFFC3C44),
    background: Color(0xFF000000),
    groupedBackground: Color(0xFF000000),
    groupedCell: Color(0xFF1C1C1E),
    elevated: Color(0xFF2C2C2E),
    label: Color(0xFFFFFFFF),
    secondaryLabel: Color(0x99EBEBF5),
    tertiaryLabel: Color(0x4DEBEBF5),
    separator: Color(0x99545458),
    fill: Color(0x3D767680),
    secondaryFill: Color(0x29767680),
    barMaterial: Color(0xB31C1C1E),
  );

  @override
  AppleTokens copyWith({Color? accent}) => AppleTokens(
    brightness: brightness,
    accent: accent ?? this.accent,
    background: background,
    groupedBackground: groupedBackground,
    groupedCell: groupedCell,
    elevated: elevated,
    label: label,
    secondaryLabel: secondaryLabel,
    tertiaryLabel: tertiaryLabel,
    separator: separator,
    fill: fill,
    secondaryFill: secondaryFill,
    barMaterial: barMaterial,
  );

  @override
  AppleTokens lerp(AppleTokens? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppleTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      accent: c(accent, other.accent),
      background: c(background, other.background),
      groupedBackground: c(groupedBackground, other.groupedBackground),
      groupedCell: c(groupedCell, other.groupedCell),
      elevated: c(elevated, other.elevated),
      label: c(label, other.label),
      secondaryLabel: c(secondaryLabel, other.secondaryLabel),
      tertiaryLabel: c(tertiaryLabel, other.tertiaryLabel),
      separator: c(separator, other.separator),
      fill: c(fill, other.fill),
      secondaryFill: c(secondaryFill, other.secondaryFill),
      barMaterial: c(barMaterial, other.barMaterial),
    );
  }
}

extension AppleStyleContext on BuildContext {
  /// The Apple tokens when the Apple Music style is on, else null.
  AppleTokens? get apple => Theme.of(this).extension<AppleTokens>();

  bool get isApple => apple != null;

  /// Tokens for layouts shared by all styles: the One UI layout tokens in the
  /// One UI style, the Apple tokens in the Apple style, or the same roles read
  /// from the Material colour scheme. [isApple] stays false in One UI.
  AppleTokens get layoutTokens =>
      oneUi?.layout ??
      apple ??
      AppleTokens.fromScheme(Theme.of(this).colorScheme);

  /// Extra bottom inset lists need where the tab bar and mini player float
  /// over the content (the Home shell reports their height through MediaQuery
  /// padding). In both styles.
  double get appleBottomInset => MediaQuery.paddingOf(this).bottom;

  /// Extra top inset lists need in the Home shell, where the header floats
  /// over the tabs and content scrolls beneath it (the shell reports the
  /// header height through MediaQuery padding), in both styles.
  double get appleTopInset => MediaQuery.paddingOf(this).top;
}
