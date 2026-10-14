import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted "Download ahead" setting: how many upcoming songs in play order
/// are downloaded in the background while one plays. 0 turns it off.
///
/// The player reads [current] synchronously when it restarts the prefetch
/// chain, so it works before any settings screen has been opened: [load] runs
/// from the player's constructor. Changes go through [set], which saves and
/// notifies listeners.
class DownloadAheadPrefs {
  DownloadAheadPrefs._();

  static const String _key = 'download_ahead_count';

  /// Choices offered in Settings.
  static const List<int> choices = [0, 1, 2, 3, 5, 10];

  /// Default: three songs ahead.
  static const int defaultCount = 3;

  static int current = defaultCount;

  static final StreamController<int> _changes =
      StreamController<int>.broadcast();

  /// Emits each change made after listening (no replay of [current]).
  static Stream<int> get changes => _changes.stream;

  /// Reads the saved value. Never throws: a missing or unreadable preference
  /// keeps the default.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _apply(_valid(prefs.getInt(_key)));
    } catch (_) {
      // Keep the default; playback must not depend on preferences.
    }
  }

  /// Makes [value] the active setting and saves it.
  static Future<void> set(int value) async {
    final v = _valid(value);
    _apply(v);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_key, v);
    } catch (_) {
      // The setting still applies for this session.
    }
  }

  static void _apply(int value) {
    current = value;
    if (!_changes.isClosed) _changes.add(value);
  }

  static int _valid(int? value) =>
      value != null && choices.contains(value) ? value : defaultCount;
}

/// The current download-ahead count, then every change.
final downloadAheadProvider = StreamProvider<int>((ref) async* {
  yield DownloadAheadPrefs.current;
  yield* DownloadAheadPrefs.changes;
});
