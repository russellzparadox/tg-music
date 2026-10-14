import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'storage_providers.dart';

/// Now Playing background style (E restyles; the enum is fixed here).
enum PlayerBackgroundStyle { standard, gradient, blur } // Default, Gradient, Blur

const playerBackgroundPrefKey = 'player_background'; // enum name; unknown -> standard
const blackThemePrefKey = 'black_theme'; // bool; default false

final playerBackgroundProvider =
    NotifierProvider<PlayerBackgroundNotifier, PlayerBackgroundStyle>(
        PlayerBackgroundNotifier.new);

class PlayerBackgroundNotifier extends Notifier<PlayerBackgroundStyle> {
  @override
  PlayerBackgroundStyle build() {
    try {
      final name =
          ref.read(sharedPreferencesProvider).getString(playerBackgroundPrefKey);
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
final blackThemeProvider =
    NotifierProvider<BlackThemeNotifier, bool>(BlackThemeNotifier.new);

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
