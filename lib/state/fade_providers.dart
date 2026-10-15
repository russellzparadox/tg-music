import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/automix.dart';

/// The "Song transitions" setting: Off, a crossfade of 2, 4 or 8 s, or
/// AutoMix (stored as -1).
enum FadeLength {
  off(0),
  s2(2),
  s4(4),
  s8(8),
  automix(-1);

  const FadeLength(this.seconds);

  /// Crossfade length in whole seconds; 0 means off, -1 means AutoMix. The
  /// player uses [FadePrefs.crossfadeSeconds], which resolves AutoMix.
  final int seconds;

  bool get isAutoMix => this == automix;
}

/// Persisted "Song transitions" setting (key kept from "Fade between songs").
///
/// The player reads [current] synchronously at every volume tick, so it works
/// before any settings screen has been opened: [load] runs from the player's
/// constructor. Changes go through [set], which saves and notifies listeners.
class FadePrefs {
  FadePrefs._();

  static const String _key = 'fade_between_songs_seconds';

  static const String _lastKey = 'fade_last_crossfade_seconds';

  /// Crossfade length AutoMix falls back to when it cannot mix: the user's
  /// last chosen crossfade, else 4 s.
  static int fallbackSeconds = 4;

  static const String _styleKey = 'automix_style';
  static const String _nextKey = 'automix_next_song';

  static FadeLength current = FadeLength.off;

  /// AutoMix options. DJ and "Follow my queue" are the defaults.
  static MixStyle mixStyle = MixStyle.dj;
  static NextSongMode nextSong = NextSongMode.followQueue;

  /// Seconds of plain crossfade to apply now: the chosen length, the AutoMix
  /// fallback, or 0 for off.
  static int get crossfadeSeconds =>
      current.isAutoMix ? fallbackSeconds : current.seconds;

  static final StreamController<FadeLength> _changes =
      StreamController<FadeLength>.broadcast();

  /// Emits each change made after listening (no replay of [current]).
  static Stream<FadeLength> get changes => _changes.stream;

  /// Reads the saved value. Never throws: a missing or unreadable preference
  /// keeps the default.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final style = prefs.getInt(_styleKey);
      if (style != null && style >= 0 && style < MixStyle.values.length) {
        mixStyle = MixStyle.values[style];
      }
      final next = prefs.getInt(_nextKey);
      if (next != null && next >= 0 && next < NextSongMode.values.length) {
        nextSong = NextSongMode.values[next];
      }
      final last = prefs.getInt(_lastKey);
      if (last != null && last > 0) fallbackSeconds = last;
      if (!prefs.containsKey(_key)) {
        _apply(FadeLength.automix); // never changed: AutoMix is the default
      } else {
        final saved = _fromSeconds(prefs.getInt(_key));
        if (saved.seconds > 0 && last == null) fallbackSeconds = saved.seconds;
        _apply(saved);
      }
    } catch (_) {
      // Keep the default; playback must not depend on preferences.
    }
  }

  /// Makes [value] the active setting and saves it.
  static Future<void> set(FadeLength value) async {
    if (value.seconds > 0) fallbackSeconds = value.seconds;
    _apply(value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_key, value.seconds);
      if (value.seconds > 0) await prefs.setInt(_lastKey, value.seconds);
    } catch (_) {
      // The setting still applies for this session.
    }
  }

  /// Sets and saves the AutoMix style.
  static Future<void> setMixStyle(MixStyle value) async {
    mixStyle = value;
    _apply(current);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_styleKey, value.index);
    } catch (_) {}
  }

  /// Sets and saves where the next song comes from.
  static Future<void> setNextSong(NextSongMode value) async {
    nextSong = value;
    _apply(current);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_nextKey, value.index);
    } catch (_) {}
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
