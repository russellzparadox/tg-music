import 'package:flutter/material.dart';

import 'apple_style.dart';

/// Design tokens for the One UI style (Settings > Appearance > Style), modelled
/// on Samsung One UI 6-7. Present as a [ThemeExtension] only on themes built by
/// `AppTheme.buildOneUi`, so widgets can read [OneUiStyleContext.oneUi] and
/// branch on [OneUiStyleContext.isOneUi]. [BuildContext.isApple] stays false in
/// this style, so the shared layouts keep their Apple placement and read
/// colours through [BuildContext.layoutTokens], which returns [layout] here.
///
/// Literal colours are allowed here because this is the palette definition.
/// No Samsung fonts, icons or assets are bundled: the system sans is used.
@immutable
class OneUiTokens extends ThemeExtension<OneUiTokens> {
  const OneUiTokens({
    required this.brightness,
    required this.accent,
    required this.accentFill,
    required this.onAccent,
    required this.background,
    required this.card,
    required this.elevated,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.separator,
    required this.fill,
    required this.switchOff,
    required this.error,
  });

  final Brightness brightness;

  /// One UI blue for text and icons: #0063D3 light, #4A9AFF dark. Both reach
  /// 4.5:1 on their page background.
  final Color accent;

  /// Fill behind white foreground: filled buttons, selected chips and switch
  /// tracks. Light = [accent]; dark = #1F6FE5 so white text reaches 4.5:1.
  final Color accentFill;

  /// Foreground on [accentFill] (filled buttons, selected chips).
  final Color onAccent;

  /// Page background behind the cards: #F6F6F6 / pure black.
  final Color background;

  /// Card and grouped cell: #FFFFFF / #171717.
  final Color card;

  /// Sheets and dialogs: #FFFFFF / #252525.
  final Color elevated;

  final Color label;
  final Color secondaryLabel;

  /// Hints and disabled text. Below 4.5:1 on the page, so it is for non-essential
  /// glyphs and hints only, as the spec gives it.
  final Color tertiaryLabel;

  /// Hairline separators inside cards.
  final Color separator;

  /// Chip and search field fill.
  final Color fill;

  /// Switch track when off.
  final Color switchOff;

  final Color error;

  bool get isDark => brightness == Brightness.dark;

  // Shape and metrics (the same in both modes).
  static const double cardRadius = 26;
  static const double gridArtRadius = 22;
  static const double rowArtRadius = 12;
  static const double sheetRadius = 28;

  /// Expanded header height as a fraction of the screen height (the large
  /// title sits centred in it; it collapses to a 56 px bar on scroll).
  static const double headerFraction = 0.35;

  static const light = OneUiTokens(
    brightness: Brightness.light,
    accent: Color(0xFF0063D3),
    accentFill: Color(0xFF0063D3),
    onAccent: Color(0xFFFFFFFF),
    background: Color(0xFFF6F6F6),
    card: Color(0xFFFFFFFF),
    elevated: Color(0xFFFFFFFF),
    label: Color(0xFF010101),
    secondaryLabel: Color(0xFF666666),
    tertiaryLabel: Color(0xFF858585),
    separator: Color(0xFFE3E3E3),
    fill: Color(0xFFEBEBEB),
    switchOff: Color(0xFFCFCFCF),
    error: Color(0xFFD32F2F),
  );

  static const dark = OneUiTokens(
    brightness: Brightness.dark,
    accent: Color(0xFF4A9AFF),
    accentFill: Color(0xFF1F6FE5),
    onAccent: Color(0xFFFFFFFF),
    background: Color(0xFF000000),
    card: Color(0xFF171717),
    elevated: Color(0xFF252525),
    label: Color(0xFFFAFAFA),
    secondaryLabel: Color(0xFFA5A5A5),
    tertiaryLabel: Color(0xFF6F6F6F),
    separator: Color(0xFF2E2E2E),
    fill: Color(0xFF2A2A2A),
    switchOff: Color(0xFF3A3A3A),
    error: Color(0xFFFF5A50),
  );

  /// The shared-layout tokens for this palette: an [AppleTokens] whose roles
  /// are filled from One UI. The flat bar and the grouped page use the page
  /// background; cards use [card]. Every role a shared layout reads is set.
  AppleTokens get layout => AppleTokens(
    brightness: brightness,
    accent: accent,
    background: background,
    groupedBackground: background,
    groupedCell: card,
    elevated: elevated,
    label: label,
    secondaryLabel: secondaryLabel,
    tertiaryLabel: tertiaryLabel,
    separator: separator,
    fill: fill,
    secondaryFill: fill.withValues(alpha: 0.5),
    barMaterial: background,
  );

  @override
  OneUiTokens copyWith({
    Brightness? brightness,
    Color? accent,
    Color? accentFill,
    Color? onAccent,
    Color? background,
    Color? card,
    Color? elevated,
    Color? label,
    Color? secondaryLabel,
    Color? tertiaryLabel,
    Color? separator,
    Color? fill,
    Color? switchOff,
    Color? error,
  }) => OneUiTokens(
    brightness: brightness ?? this.brightness,
    accent: accent ?? this.accent,
    accentFill: accentFill ?? this.accentFill,
    onAccent: onAccent ?? this.onAccent,
    background: background ?? this.background,
    card: card ?? this.card,
    elevated: elevated ?? this.elevated,
    label: label ?? this.label,
    secondaryLabel: secondaryLabel ?? this.secondaryLabel,
    tertiaryLabel: tertiaryLabel ?? this.tertiaryLabel,
    separator: separator ?? this.separator,
    fill: fill ?? this.fill,
    switchOff: switchOff ?? this.switchOff,
    error: error ?? this.error,
  );

  @override
  OneUiTokens lerp(ThemeExtension<OneUiTokens>? other, double t) {
    if (other is! OneUiTokens) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return OneUiTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      accent: c(accent, other.accent),
      accentFill: c(accentFill, other.accentFill),
      onAccent: c(onAccent, other.onAccent),
      background: c(background, other.background),
      card: c(card, other.card),
      elevated: c(elevated, other.elevated),
      label: c(label, other.label),
      secondaryLabel: c(secondaryLabel, other.secondaryLabel),
      tertiaryLabel: c(tertiaryLabel, other.tertiaryLabel),
      separator: c(separator, other.separator),
      fill: c(fill, other.fill),
      switchOff: c(switchOff, other.switchOff),
      error: c(error, other.error),
    );
  }
}

extension OneUiStyleContext on BuildContext {
  /// The One UI tokens when the One UI style is on, else null.
  OneUiTokens? get oneUi => Theme.of(this).extension<OneUiTokens>();

  /// True only in the One UI style. [BuildContext.isApple] is false here.
  bool get isOneUi => oneUi != null;
}
