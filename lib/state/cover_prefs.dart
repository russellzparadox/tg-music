import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted "Auto-load covers" setting: when on, the app fetches Telegram's
/// cover thumbnail for every visible song that has no cover yet, in the
/// background, and again as new songs sync in.
///
/// [current] is read synchronously by the auto loader. Changes go through
/// [set], which saves and notifies listeners. Same shape as
/// [DownloadAheadPrefs].
class CoverAutoLoadPrefs {
  CoverAutoLoadPrefs._();

  static const String _key = 'auto_load_covers';

  /// Default: on, so covers show up without visiting Settings.
  static const bool defaultValue = true;

  static bool current = defaultValue;

  static final StreamController<bool> _changes =
      StreamController<bool>.broadcast();

  /// Emits each change made after listening (no replay of [current]).
  static Stream<bool> get changes => _changes.stream;

  /// Reads the saved value. Never throws: a missing or unreadable preference
  /// keeps the default.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _apply(prefs.getBool(_key) ?? defaultValue);
    } catch (_) {
      // Keep the default; covers are a convenience, not a requirement.
    }
  }

  /// Makes [value] the active setting and saves it.
  static Future<void> set(bool value) async {
    _apply(value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (_) {
      // The setting still applies for this session.
    }
  }

  static void _apply(bool value) {
    current = value;
    if (!_changes.isClosed) _changes.add(value);
  }
}

/// The current auto-load setting, then every change.
final coverAutoLoadProvider = StreamProvider<bool>((ref) async* {
  yield CoverAutoLoadPrefs.current;
  yield* CoverAutoLoadPrefs.changes;
});
