import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Length of the "Fade between songs" crossfade (Off, 2 s, 4 s or 8 s).
enum FadeLength {
  off(0),
  s2(2),
  s4(4),
  s8(8);

  const FadeLength(this.seconds);

  /// Fade length in whole seconds; 0 means off.
  final int seconds;
}

/// Persisted "Fade between songs" setting.
///
/// The player reads [current] synchronously at every volume tick, so it works
/// before any settings screen has been opened: [load] runs from the player's
/// constructor. Changes go through [set], which saves and notifies listeners.
class FadePrefs {
  FadePrefs._();

  static const String _key = 'fade_between_songs_seconds';

  static FadeLength current = FadeLength.off;

  static final StreamController<FadeLength> _changes =
      StreamController<FadeLength>.broadcast();

  /// Emits each change made after listening (no replay of [current]).
  static Stream<FadeLength> get changes => _changes.stream;

  /// Reads the saved value. Never throws: a missing or unreadable preference
  /// keeps the default (off).
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _apply(_fromSeconds(prefs.getInt(_key)));
    } catch (_) {
      // Keep the default; playback must not depend on preferences.
    }
  }

  /// Makes [value] the active setting and saves it.
  static Future<void> set(FadeLength value) async {
    _apply(value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_key, value.seconds);
    } catch (_) {
      // The setting still applies for this session.
    }
  }

  static void _apply(FadeLength value) {
    current = value;
    if (!_changes.isClosed) _changes.add(value);
  }

  static FadeLength _fromSeconds(int? seconds) {
    for (final v in FadeLength.values) {
      if (v.seconds == seconds) return v;
    }
    return FadeLength.off;
  }
}

/// The current fade setting, then every change.
final fadeLengthProvider = StreamProvider<FadeLength>((ref) async* {
  yield FadePrefs.current;
  yield* FadePrefs.changes;
});
