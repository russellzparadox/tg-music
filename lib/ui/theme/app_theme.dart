import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'accent.dart';
import 'apple_style.dart';
import 'expressive_shapes.dart';
import 'oneui_style.dart';

/// Material 3 Expressive theme built from a [ColorScheme] (dynamic or seeded).
class AppTheme {
  AppTheme._();

  static const Color seed = Color(0xFF6750A4);

  /// Fallback when the device has no dynamic color. `vibrant` is more
  /// saturated than the default tonal spot, which suits Expressive.
  static ColorScheme fallbackScheme(Brightness brightness) =>
      ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
      );

  static TextTheme _emphasize(TextTheme t) {
    TextStyle? w(TextStyle? s, FontWeight weight, [double? ls]) =>
        s?.copyWith(fontWeight: weight, letterSpacing: ls);
    return t.copyWith(
      displayLarge: w(t.displayLarge, FontWeight.w800, -1),
      displayMedium: w(t.displayMedium, FontWeight.w800, -0.5),
      displaySmall: w(t.displaySmall, FontWeight.w800, -0.5),
      headlineLarge: w(t.headlineLarge, FontWeight.w800, -0.25),
      headlineMedium: w(t.headlineMedium, FontWeight.w700),
      headlineSmall: w(t.headlineSmall, FontWeight.w700),
      titleLarge: w(t.titleLarge, FontWeight.w700),
      titleMedium: w(t.titleMedium, FontWeight.w700),
      titleSmall: w(t.titleSmall, FontWeight.w700),
      labelLarge: w(t.labelLarge, FontWeight.w700),
      labelMedium: w(t.labelMedium, FontWeight.w600),
    );
  }

  /// [accent] fitted for One UI: text on the page and [OneUiTokens.onAccent]
  /// on the fill both reach AA.
  static Color fitAccent(Color accent, OneUiTokens base) =>
      fitLightness(accent, background: base.background, ink: base.onAccent);

  /// Pure black variant of a dark scheme (Settings > Pure black theme): the
  /// surface ladder goes to black and near-black (saves power on OLED), every
  /// accent role stays. Light schemes are returned unchanged. Literal colors
  /// are allowed here because this is the theme definition.
  static ColorScheme toBlack(ColorScheme dark) {
    if (dark.brightness != Brightness.dark) return dark;
    return dark.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF0B0B0B),
      surfaceContainer: const Color(0xFF111111),
      surfaceContainerHigh: const Color(0xFF191919),
      surfaceContainerHighest: const Color(0xFF222222),
    );
  }

  static ThemeData build(ColorScheme scheme) {
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    const stadium = StadiumBorder();
    return base.copyWith(
      textTheme: _emphasize(base.textTheme),
      scaffoldBackgroundColor: scheme.surface,
      navigationBarTheme: NavigationBarThemeData(
        height: 80,
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: stadium,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w600,
          ),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: base.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w800,
          color: scheme.onSurface,
        ),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
        ),
      ),
      cardTheme: CardThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.xl),
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.xl),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 56),
          shape: stadium,
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 56),
          shape: stadium,
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: stadium,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.m),
        ),
        // A labelStyle replaces the chip's default one, colour included, so
        // it must carry the colour: without it the label falls back to the
        // engine's white, which vanishes on a light surface.
        labelStyle: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.38)
                : s.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        constraints: const BoxConstraints(minHeight: 56),
        shape: const WidgetStatePropertyAll(stadium),
      ),
      // The full-screen search view reads as a library page: page surface,
      // no tint or divider, rows come from TrackTile.
      searchViewTheme: SearchViewThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        dividerColor: Colors.transparent,
        headerHeight: 56,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 18,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide(color: scheme.error, width: 2),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.l),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        strokeCap: StrokeCap.round,
      ),
    );
  }

  /// Apple Music style theme (Settings > Appearance > Style). Every colour
  /// comes from [AppleTokens]; the [ColorScheme] is Apple-coloured too so
  /// screens that still read Material roles look right without changes.
  /// [accent] (the phone's Material You primary, under the System accent)
  /// replaces the built-in accent, lightened or darkened until it passes AA.
  static ThemeData buildApple(Brightness brightness, {Color? accent}) {
    final tokens = brightness == Brightness.dark
        ? AppleTokens.dark
        : AppleTokens.light;
    final t = accent == null
        ? tokens
        : tokens.copyWith(
            accent: fitLightness(accent, background: tokens.background),
          );
    // Solid approximations of the translucent label colours for roles that
    // must be opaque.
    final scheme = ColorScheme(
      brightness: brightness,
      primary: t.accent,
      onPrimary: Colors.white,
      primaryContainer: t.fill,
      onPrimaryContainer: t.label,
      secondary: t.accent,
      onSecondary: Colors.white,
      secondaryContainer: t.fill,
      onSecondaryContainer: t.label,
      tertiary: t.accent,
      onTertiary: Colors.white,
      tertiaryContainer: t.secondaryFill,
      onTertiaryContainer: t.label,
      // iOS red misses 4.5:1 on white (3.6:1), as a label or under white text.
      error: t.isDark ? const Color(0xFFFF453A) : const Color(0xFFD70015),
      onError: Colors.white,
      surface: t.background,
      onSurface: t.label,
      onSurfaceVariant: t.secondaryLabel,
      outline: t.tertiaryLabel,
      outlineVariant: t.separator,
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceTint: Colors.transparent,
      inverseSurface: t.isDark ? Colors.white : const Color(0xFF1C1C1E),
      onInverseSurface: t.isDark ? Colors.black : Colors.white,
      inversePrimary: t.accent,
      surfaceDim: t.background,
      surfaceBright: t.background,
      surfaceContainerLowest: t.background,
      surfaceContainerLow: t.groupedBackground,
      surfaceContainer: t.groupedCell,
      // Light elevated is white, which vanishes on a white page: use gray5.
      surfaceContainerHigh: t.isDark ? t.elevated : const Color(0xFFE5E5EA),
      surfaceContainerHighest: t.fill,
    );
    const green = Color(0xFF34C759);
    TextStyle ts(double size, FontWeight w, {double ls = 0, Color? color}) =>
        TextStyle(
          fontSize: size,
          fontWeight: w,
          letterSpacing: ls,
          height: 1.25,
          color: color ?? t.label,
        );
    final textTheme = TextTheme(
      displayLarge: ts(40, FontWeight.w700, ls: -0.6),
      displayMedium: ts(36, FontWeight.w700, ls: -0.5),
      displaySmall: ts(34, FontWeight.w700, ls: -0.4),
      headlineLarge: ts(34, FontWeight.w700, ls: -0.4),
      headlineMedium: ts(28, FontWeight.w700, ls: -0.3),
      headlineSmall: ts(22, FontWeight.w700, ls: -0.2),
      titleLarge: ts(20, FontWeight.w600, ls: -0.2),
      titleMedium: ts(17, FontWeight.w600, ls: -0.2),
      titleSmall: ts(15, FontWeight.w600, ls: -0.1),
      bodyLarge: ts(17, FontWeight.w400, ls: -0.2),
      bodyMedium: ts(15, FontWeight.w400, ls: -0.1),
      bodySmall: ts(13, FontWeight.w400, color: t.secondaryLabel),
      labelLarge: ts(15, FontWeight.w600, ls: -0.1),
      labelMedium: ts(13, FontWeight.w500, color: t.secondaryLabel),
      labelSmall: ts(11, FontWeight.w500, color: t.secondaryLabel),
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
    );
    final rounded12 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return base.copyWith(
      extensions: [t],
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      scaffoldBackgroundColor: t.background,
      canvasColor: t.background,
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: t.fill,
      hoverColor: Colors.transparent,
      dividerColor: t.separator,
      dividerTheme: DividerThemeData(
        color: t.separator,
        thickness: 0.5,
        space: 0.5,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.fuchsia: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: t.background,
        foregroundColor: t.label,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: t.accent),
        actionsIconTheme: IconThemeData(color: t.accent),
        titleTextStyle: ts(17, FontWeight.w600, ls: -0.2),
      ),
      iconTheme: IconThemeData(color: t.label),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: t.accent),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        minVerticalPadding: 8,
        iconColor: t.accent,
        textColor: t.label,
        titleTextStyle: ts(17, FontWeight.w400, ls: -0.2),
        subtitleTextStyle: ts(13, FontWeight.w400, color: t.secondaryLabel),
        shape: const RoundedRectangleBorder(),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: t.groupedCell,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppleTokens.cellRadius),
        ),
      ),
      // Dialogs, sheets and menus are opaque: without a backdrop blur of
      // their own, any translucency lets the page behind ghost through the
      // text. Sheets that can be wrapped add the real glass instead
      // (AppleGlassSheet, GlassSheetSurface).
      dialogTheme: DialogThemeData(
        backgroundColor: t.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        titleTextStyle: ts(17, FontWeight.w600, ls: -0.3),
        contentTextStyle: ts(13, FontWeight.w400, color: t.label),
        actionsPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        dragHandleColor: t.tertiaryLabel,
        dragHandleSize: const Size(36, 5),
        backgroundColor: t.elevated,
        modalBackgroundColor: t.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppleTokens.sheetRadius + 6),
          ),
        ),
      ),
      // No colours here: FilledButton.tonal reads this style too, and would
      // look like the primary button. The scheme gives the filled button
      // primary / onPrimary (the accent) and the tonal one secondaryContainer.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 50),
          shape: rounded12,
          elevation: 0,
          textStyle: ts(17, FontWeight.w600, ls: -0.2),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: t.fill,
          foregroundColor: t.accent,
          minimumSize: const Size(64, 50),
          shape: rounded12,
          elevation: 0,
          textStyle: ts(17, FontWeight.w600, ls: -0.2),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.accent,
          minimumSize: const Size(64, 50),
          shape: rounded12,
          side: BorderSide(color: t.separator, width: 0.5),
          textStyle: ts(17, FontWeight.w600, ls: -0.2),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: t.accent,
          shape: rounded12,
          textStyle: ts(17, FontWeight.w400, ls: -0.2),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: t.accent,
        foregroundColor: Colors.white,
        elevation: 2,
        // Stadium, not circle: a circle clips the label of the extended FAB.
        // For a square icon-only FAB this is still a circle.
        shape: const StadiumBorder(),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: WidgetStatePropertyAll(
            BorderSide(color: t.separator, width: 0.5),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) =>
                s.contains(WidgetState.selected) ? t.fill : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? t.label : t.accent,
          ),
          textStyle: WidgetStatePropertyAll(ts(13, FontWeight.w500)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: t.fill,
        selectedColor: t.accent,
        side: BorderSide.none,
        showCheckmark: false,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        // White on the accent when selected (the label would otherwise stay
        // black in light mode).
        labelStyle: ts(13, FontWeight.w500).copyWith(
          color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.white : t.label,
          ),
        ),
        secondaryLabelStyle: ts(13, FontWeight.w500, color: Colors.white),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? green
              : (t.isDark ? const Color(0xFF39393D) : const Color(0xFFE9E9EA)),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        thumbIcon: const WidgetStatePropertyAll(null),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: t.accent,
        inactiveTrackColor: t.fill,
        thumbColor: Colors.white,
        overlayColor: Colors.transparent,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: t.accent,
        linearTrackColor: t.fill,
        strokeCap: StrokeCap.round,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.accent : null,
        ),
        shape: const CircleBorder(),
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStatePropertyAll(t.accent)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: t.fill,
        hintStyle: ts(17, FontWeight.w400, color: t.secondaryLabel),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: t.accent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: scheme.error, width: 1.5),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: t.accent,
        selectionHandleColor: t.accent,
        selectionColor: t.accent.withValues(alpha: 0.3),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(t.fill),
        constraints: const BoxConstraints(minHeight: 36),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 8),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        textStyle: WidgetStatePropertyAll(ts(17, FontWeight.w400)),
        hintStyle: WidgetStatePropertyAll(
          ts(17, FontWeight.w400, color: t.secondaryLabel),
        ),
      ),
      searchViewTheme: SearchViewThemeData(
        backgroundColor: t.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        dividerColor: Colors.transparent,
        headerHeight: 52,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: t.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: ts(17, FontWeight.w400, ls: -0.2),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(t.elevated),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: t.isDark
            ? const Color(0xFF3A3A3C)
            : const Color(0xFF2C2C2E),
        contentTextStyle: ts(15, FontWeight.w500, color: Colors.white),
        // The snackbar is dark in both modes: the dark-mode accent is too
        // dark on it (3:1), so the action is a lighter tint of it.
        actionTextColor: const Color(0xFFFF6B70),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: t.elevated,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: ts(13, FontWeight.w400),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 56,
        backgroundColor: t.barMaterial.withValues(alpha: 0.6),
        indicatorColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? t.accent
                : t.secondaryLabel,
            size: 26,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => ts(
            10,
            FontWeight.w500,
            color: s.contains(WidgetState.selected)
                ? t.accent
                : t.secondaryLabel,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: t.background,
        indicatorColor: t.fill,
        selectedIconTheme: IconThemeData(color: t.accent),
        unselectedIconTheme: IconThemeData(color: t.secondaryLabel),
        selectedLabelTextStyle: ts(11, FontWeight.w500, color: t.accent),
        unselectedLabelTextStyle: ts(
          11,
          FontWeight.w500,
          color: t.secondaryLabel,
        ),
      ),
    );
  }

  /// One UI style theme (Settings > Appearance > Style), modelled on Samsung
  /// One UI 6-7. Every colour comes from [OneUiTokens]; the [ColorScheme] is
  /// built from the same palette, and dynamic colour is ignored in this style.
  /// No Samsung fonts or assets: the system sans is used.
  /// [accent] replaces both the text accent and the fill (the System accent),
  /// each fitted to pass AA against the page and the white foreground.
  static ThemeData buildOneUi(Brightness brightness, {Color? accent}) {
    final tokens = brightness == Brightness.dark
        ? OneUiTokens.dark
        : OneUiTokens.light;
    final t = accent == null
        ? tokens
        : tokens.copyWith(
            accent: fitAccent(accent, tokens),
            accentFill: fitAccent(accent, tokens),
          );
    final scheme = ColorScheme(
      brightness: brightness,
      // The filled button reads primary, so it is the fill shade that holds
      // white text (t.accent stays the text/icon accent in the tokens).
      primary: t.accentFill,
      onPrimary: t.onAccent,
      primaryContainer: t.accentFill,
      onPrimaryContainer: t.onAccent,
      secondary: t.accent,
      onSecondary: t.onAccent,
      secondaryContainer: t.fill,
      onSecondaryContainer: t.label,
      tertiary: t.accent,
      onTertiary: t.onAccent,
      tertiaryContainer: t.fill,
      onTertiaryContainer: t.label,
      error: t.error,
      onError: Colors.white,
      surface: t.background,
      onSurface: t.label,
      onSurfaceVariant: t.secondaryLabel,
      outline: t.tertiaryLabel,
      outlineVariant: t.separator,
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceTint: Colors.transparent,
      inverseSurface: t.isDark
          ? const Color(0xFFE8E8E8)
          : const Color(0xFF2A2A2A),
      onInverseSurface: t.isDark ? Colors.black : Colors.white,
      inversePrimary: t.accent,
      surfaceDim: t.background,
      surfaceBright: t.background,
      surfaceContainerLowest: t.background,
      surfaceContainerLow: t.background,
      surfaceContainer: t.card,
      surfaceContainerHigh: t.elevated,
      surfaceContainerHighest: t.fill,
    );
    TextStyle ts(double size, FontWeight w, {double ls = 0, Color? color}) =>
        TextStyle(
          fontSize: size,
          fontWeight: w,
          letterSpacing: ls,
          height: 1.25,
          color: color ?? t.label,
        );
    final textTheme = TextTheme(
      displayLarge: ts(40, FontWeight.w700, ls: -0.6),
      displayMedium: ts(36, FontWeight.w700, ls: -0.5),
      // Large title of the expanded header (32 w700).
      displaySmall: ts(32, FontWeight.w700, ls: -0.4),
      headlineLarge: ts(32, FontWeight.w700, ls: -0.4),
      headlineMedium: ts(26, FontWeight.w700, ls: -0.3),
      headlineSmall: ts(22, FontWeight.w700, ls: -0.2),
      // App bar title (20 w700).
      titleLarge: ts(20, FontWeight.w700, ls: -0.2),
      // List title (17 w500).
      titleMedium: ts(17, FontWeight.w500, ls: -0.2),
      // Section header (14 w700); the shell colours it in the accent.
      titleSmall: ts(14, FontWeight.w700, ls: -0.1),
      bodyLarge: ts(17, FontWeight.w400, ls: -0.2),
      bodyMedium: ts(15, FontWeight.w400, ls: -0.1),
      // Subtitle (14 w400 secondary).
      bodySmall: ts(14, FontWeight.w400, color: t.secondaryLabel),
      // Button labels (15 w700).
      labelLarge: ts(15, FontWeight.w700, ls: -0.1),
      labelMedium: ts(13, FontWeight.w500, color: t.secondaryLabel),
      labelSmall: ts(11, FontWeight.w500, color: t.secondaryLabel),
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
    );
    const pill = StadiumBorder();
    final cardRadius = BorderRadius.circular(OneUiTokens.cardRadius);
    const sheetTop = BorderRadius.vertical(
      top: Radius.circular(OneUiTokens.sheetRadius),
    );
    return base.copyWith(
      extensions: [t],
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      scaffoldBackgroundColor: t.background,
      canvasColor: t.background,
      // A soft ripple (One UI keeps one, unlike iOS), not Material's sparkle.
      splashFactory: InkRipple.splashFactory,
      splashColor: t.accent.withValues(alpha: 0.12),
      highlightColor: t.fill,
      hoverColor: Colors.transparent,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: ZoomPageTransitionsBuilder(),
          TargetPlatform.fuchsia: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
          TargetPlatform.macOS: ZoomPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
        },
      ),
      dividerColor: t.separator,
      dividerTheme: DividerThemeData(
        color: t.separator,
        thickness: 0.5,
        space: 0.5,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: t.background,
        foregroundColor: t.label,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: t.label),
        actionsIconTheme: IconThemeData(color: t.label),
        titleTextStyle: ts(20, FontWeight.w700, ls: -0.2),
      ),
      iconTheme: IconThemeData(color: t.label),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: t.label),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        minVerticalPadding: 8,
        iconColor: t.label,
        textColor: t.label,
        titleTextStyle: ts(17, FontWeight.w500, ls: -0.2),
        subtitleTextStyle: ts(14, FontWeight.w400, color: t.secondaryLabel),
        shape: const RoundedRectangleBorder(),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: t.card,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: cardRadius),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.accentFill : t.switchOff,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        thumbIcon: const WidgetStatePropertyAll(null),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: t.fill,
        selectedColor: t.accentFill,
        disabledColor: t.fill.withValues(alpha: 0.5),
        side: BorderSide.none,
        showCheckmark: false,
        shape: pill,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        // A labelStyle replaces the chip's default one, colour included, so it
        // carries explicit colours for each state.
        labelStyle: ts(14, FontWeight.w600).copyWith(
          color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.disabled)
                ? t.label.withValues(alpha: 0.38)
                : s.contains(WidgetState.selected)
                ? t.onAccent
                : t.label,
          ),
        ),
        secondaryLabelStyle: ts(14, FontWeight.w600, color: t.onAccent),
      ),
      // Filled = accent pill (scheme primary / onPrimary). The colours are not
      // set here: FilledButton.tonal reads this style too and would look like
      // the primary button. Tonal takes secondaryContainer (the grey fill).
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          disabledBackgroundColor: t.fill,
          disabledForegroundColor: t.secondaryLabel,
          minimumSize: const Size(64, 48),
          elevation: 0,
          shape: pill,
          textStyle: ts(15, FontWeight.w700),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: t.fill,
          foregroundColor: t.label,
          minimumSize: const Size(64, 48),
          elevation: 0,
          shape: pill,
          textStyle: ts(15, FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.accent,
          minimumSize: const Size(64, 48),
          shape: pill,
          side: BorderSide(color: t.separator),
          textStyle: ts(15, FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: t.accent,
          shape: pill,
          textStyle: ts(15, FontWeight.w700),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(pill),
          side: const WidgetStatePropertyAll(BorderSide.none),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? t.accentFill : t.fill,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? t.onAccent : t.label,
          ),
          textStyle: WidgetStatePropertyAll(ts(14, FontWeight.w600)),
        ),
      ),
      // Dialogs rise from the bottom: the widget wraps them in a Dialog with
      // Alignment.bottomCenter (the theme carries the alignment and inset too).
      dialogTheme: DialogThemeData(
        backgroundColor: t.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        alignment: Alignment.bottomCenter,
        insetPadding: const EdgeInsets.all(12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OneUiTokens.sheetRadius),
        ),
        titleTextStyle: ts(20, FontWeight.w700, ls: -0.2),
        contentTextStyle: ts(15, FontWeight.w400, color: t.secondaryLabel),
        actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        dragHandleColor: t.tertiaryLabel,
        dragHandleSize: const Size(36, 4),
        backgroundColor: t.elevated,
        modalBackgroundColor: t.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: sheetTop),
      ),
      // Flat bar on the page background: no indicator pill. The selected tab
      // is marked by its label colour and weight (plus the shell's accent dot).
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: t.background,
        indicatorColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? t.label
                : t.secondaryLabel,
            size: 24,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => ts(
            12,
            s.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w400,
            color: s.contains(WidgetState.selected)
                ? t.label
                : t.secondaryLabel,
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: t.accent,
        inactiveTrackColor: t.fill,
        thumbColor: t.accent,
        overlayColor: t.accent.withValues(alpha: 0.12),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      // Pill search field: fill colour, 44 high, no outline.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: t.fill,
        hintStyle: ts(16, FontWeight.w400, color: t.secondaryLabel),
        labelStyle: ts(16, FontWeight.w400, color: t.secondaryLabel),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        isDense: true,
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide.none,
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide.none,
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide.none,
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide(color: t.error, width: 1.5),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide(color: t.error, width: 1.5),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: t.accent,
        selectionHandleColor: t.accent,
        selectionColor: t.accent.withValues(alpha: 0.3),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(t.fill),
        constraints: const BoxConstraints(minHeight: 44),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 16),
        ),
        shape: const WidgetStatePropertyAll(pill),
        textStyle: WidgetStatePropertyAll(ts(16, FontWeight.w400)),
        hintStyle: WidgetStatePropertyAll(
          ts(16, FontWeight.w400, color: t.secondaryLabel),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // The bar is dark in both modes; the action is a lighter tint of the
        // accent (5.9:1 on the bar, where the accent itself is too dark).
        backgroundColor: const Color(0xFF2A2A2A),
        contentTextStyle: ts(15, FontWeight.w500, color: Colors.white),
        actionTextColor: const Color(0xFF6DA9FF),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OneUiTokens.cardRadius),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: t.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        textStyle: ts(16, FontWeight.w400),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(t.elevated),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          ),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: t.accent,
        linearTrackColor: t.fill,
        circularTrackColor: t.fill,
        linearMinHeight: 4,
        strokeCap: StrokeCap.round,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.accentFill : null,
        ),
        shape: const CircleBorder(),
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStatePropertyAll(t.accent)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: t.accentFill,
        foregroundColor: t.onAccent,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
    );
  }
}
