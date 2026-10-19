import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart' show Brightness, Color, ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'storage_providers.dart';

/// Now Playing background style (E restyles; the enum is fixed here).
enum PlayerBackgroundStyle {
  standard,
  gradient,
  blur,
  solid,
} // Default, Gradient, Blur, Solid (one flat colour from the cover)

const playerBackgroundPrefKey =
    'player_background'; // enum name; unknown -> standard
const blackThemePrefKey = 'black_theme'; // bool; default false

final playerBackgroundProvider =
    NotifierProvider<PlayerBackgroundNotifier, PlayerBackgroundStyle>(
      PlayerBackgroundNotifier.new,
    );

class PlayerBackgroundNotifier extends Notifier<PlayerBackgroundStyle> {
  @override
  PlayerBackgroundStyle build() {
    try {
      final name = ref
          .read(sharedPreferencesProvider)
          .getString(playerBackgroundPrefKey);
      for (final s in PlayerBackgroundStyle.values) {
        if (s.name == name) return s;
      }
    } catch (_) {
      // Preferences not available (tests): keep the default.
    }
    return PlayerBackgroundStyle.standard;
  }

  Future<void> set(PlayerBackgroundStyle style) async {
    state = style;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setString(playerBackgroundPrefKey, style.name);
    } catch (_) {}
  }
}

/// "Pure black theme" setting, persisted.
final blackThemeProvider = NotifierProvider<BlackThemeNotifier, bool>(
  BlackThemeNotifier.new,
);

class BlackThemeNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref.read(sharedPreferencesProvider).getBool(blackThemePrefKey) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await ref.read(sharedPreferencesProvider).setBool(blackThemePrefKey, on);
    } catch (_) {}
  }
}

/// The app's visual style: the Material 3 Expressive look, a look modelled on
/// Apple Music (large bold titles, flat grouped lists, a pink-red accent,
/// translucent bars, art-tinted player and big left-aligned lyrics), or a
/// look modelled on Samsung One UI (rounded cards on grey, a blue accent,
/// bottom-anchored dialogs, pill controls).
enum AppStyle { material, apple, oneUi }

const appStylePrefKey = 'app_style'; // enum name; unknown -> apple
const themeModePrefKey = 'theme_mode'; // system | light | dark

final appStyleProvider = NotifierProvider<AppStyleNotifier, AppStyle>(
  AppStyleNotifier.new,
);

class AppStyleNotifier extends Notifier<AppStyle> {
  @override
  AppStyle build() {
    try {
      final name = ref
          .read(sharedPreferencesProvider)
          .getString(appStylePrefKey);
      for (final s in AppStyle.values) {
        if (s.name == name) return s;
      }
    } catch (_) {}
    return AppStyle.apple;
  }

  Future<void> set(AppStyle style) async {
    state = style;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setString(appStylePrefKey, style.name);
    } catch (_) {}
  }
}

/// Where the accent colour comes from: the phone's Material You accent
/// ([system]) or the style's built-in one ([style]).
enum AccentSource { system, style }

const accentSourcePrefKey =
    'accent_source'; // enum name; unset -> style default

/// The stored accent choice, or null when none was made: the default then
/// follows the style (System under Material, Style default otherwise).
final accentSourceProvider =
    NotifierProvider<AccentSourceNotifier, AccentSource?>(
      AccentSourceNotifier.new,
    );

class AccentSourceNotifier extends Notifier<AccentSource?> {
  @override
  AccentSource? build() {
    try {
      final name = ref
          .read(sharedPreferencesProvider)
          .getString(accentSourcePrefKey);
      for (final s in AccentSource.values) {
        if (s.name == name) return s;
      }
    } catch (_) {}
    return null;
  }

  Future<void> set(AccentSource source) async {
    state = source;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setString(accentSourcePrefKey, source.name);
    } catch (_) {}
  }
}

/// The accent source in effect: the stored choice, else the style's default.
final effectiveAccentSourceProvider = Provider<AccentSource>((ref) {
  final chosen = ref.watch(accentSourceProvider);
  if (chosen != null) return chosen;
  return ref.watch(appStyleProvider) == AppStyle.material
      ? AccentSource.system
      : AccentSource.style;
});

/// The phone's Material You primaries, light and dark. Both are null where
/// dynamic colour is not available (before Android 12, or before the platform
/// answers). Read by the Android home widget; the app itself reads the same
/// palette through DynamicColorBuilder.
final systemAccentProvider = FutureProvider<({Color? light, Color? dark})>((
  ref,
) async {
  try {
    final palette = await DynamicColorPlugin.getCorePalette();
    if (palette == null) return (light: null, dark: null);
    return (
      light: palette.toColorScheme().primary,
      dark: palette.toColorScheme(brightness: Brightness.dark).primary,
    );
  } catch (_) {
    return (light: null, dark: null);
  }
});

/// Light, dark or follow the system.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    try {
      final name = ref
          .read(sharedPreferencesProvider)
          .getString(themeModePrefKey);
      for (final m in ThemeMode.values) {
        if (m.name == name) return m;
      }
    } catch (_) {}
    return ThemeMode.system;
  }

  Future<void> set(ThemeMode mode) async {
    state = mode;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setString(themeModePrefKey, mode.name);
    } catch (_) {}
  }
}

/// How many visual effects the UI draws. Reduced and Off trade the blur,
/// glow and ambient motion of the Apple style for speed.
///  - full: Liquid Glass blur, lyric blur/glow, animated art background.
///  - reduced: no blur or glow anywhere (flat tinted surfaces), a still art
///    background, no staggered list entrance; marquee and dots still move.
///  - off: reduced, plus no marquee, breathing dots or droplet stretch.
enum EffectsLevel { full, reduced, off }

const effectsLevelPrefKey = 'effects_level'; // enum name; unknown -> full

final effectsLevelProvider =
    NotifierProvider<EffectsLevelNotifier, EffectsLevel>(
      EffectsLevelNotifier.new,
    );

class EffectsLevelNotifier extends Notifier<EffectsLevel> {
  @override
  EffectsLevel build() {
    try {
      final name = ref
          .read(sharedPreferencesProvider)
          .getString(effectsLevelPrefKey);
      for (final l in EffectsLevel.values) {
        if (l.name == name) return l;
      }
    } catch (_) {}
    return EffectsLevel.full;
  }

  Future<void> set(EffectsLevel level) async {
    state = level;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setString(effectsLevelPrefKey, level.name);
    } catch (_) {}
  }
}
