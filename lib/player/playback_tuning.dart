import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';
import 'player_service.dart';
import 'replaygain.dart';

/// Speed, pitch, skip silence and volume normalization, as one value.
class TuningSettings {
  const TuningSettings({
    this.speed = 1.0,
    this.pitch = 1.0,
    this.skipSilence = false,
    this.normalize = false,
  });
  final double speed, pitch;
  final bool skipSilence, normalize;
  static const defaults = TuningSettings();
  bool get isDefault => this == defaults;

  static const double minRate = 0.5;
  static const double maxRate = 2.0;

  TuningSettings copyWith({
    double? speed,
    double? pitch,
    bool? skipSilence,
    bool? normalize,
  }) => TuningSettings(
    speed: speed ?? this.speed,
    pitch: pitch ?? this.pitch,
    skipSilence: skipSilence ?? this.skipSilence,
    normalize: normalize ?? this.normalize,
  );

  /// Speed and pitch inside 0.5..2.0 (NaN falls back to 1.0).
  TuningSettings clamped() => TuningSettings(
    speed: clampRate(speed),
    pitch: clampRate(pitch),
    skipSilence: skipSilence,
    normalize: normalize,
  );

  static double clampRate(double v) =>
      v.isNaN ? 1.0 : v.clamp(minRate, maxRate).toDouble();

  @override
  bool operator ==(Object other) =>
      other is TuningSettings &&
      other.speed == speed &&
      other.pitch == pitch &&
      other.skipSilence == skipSilence &&
      other.normalize == normalize;

  @override
  int get hashCode => Object.hash(speed, pitch, skipSilence, normalize);

  @override
  String toString() =>
      'TuningSettings(speed: $speed, pitch: $pitch, skipSilence: $skipSilence, normalize: $normalize)';
}

/// Persists [TuningSettings] in preferences and forwards them to the player.
/// Platform failures (e.g. pitch unsupported) are logged, never thrown.
class PlaybackTuning {
  PlaybackTuning(this.prefs, this.player, {GainResolver? gainResolver})
    : _gainResolver = gainResolver ?? replayGainFor;
  final SharedPreferences prefs;
  final PlayerService player;
  final GainResolver _gainResolver;

  static const speedKey = 'tune_speed';
  static const pitchKey = 'tune_pitch';
  static const skipSilenceKey = 'tune_skip_silence';
  static const normalizeKey = 'tune_normalize';

  TuningSettings _settings = TuningSettings.defaults;
  final StreamController<TuningSettings> _changes =
      StreamController<TuningSettings>.broadcast();

  TuningSettings get settings => _settings;
  Stream<TuningSettings> get stream => _changes.stream;

  /// Called once from main, before any track loads: loads the saved values
  /// and applies every field. just_audio keeps speed/pitch set before a
  /// source exists, so applying early is correct.
  Future<void> applySaved() async {
    _settings = _load();
    player.gainResolver = _gainResolver;
    _emit();
    final s = _settings;
    await _apply('speed', () => player.setSpeed(s.speed));
    await _apply('pitch', () => player.setPitch(s.pitch));
    await _apply('skip silence', () => player.setSkipSilence(s.skipSilence));
    await _apply('normalize', () => player.setNormalize(s.normalize));
  }

  /// Stores [s] (clamped), emits it, then forwards only the changed fields.
  Future<void> update(TuningSettings s) async {
    final next = s.clamped();
    final prev = _settings;
    _settings = next;
    await _save(next);
    _emit();
    if (next.speed != prev.speed) {
      await _apply('speed', () => player.setSpeed(next.speed));
    }
    if (next.pitch != prev.pitch) {
      await _apply('pitch', () => player.setPitch(next.pitch));
    }
    if (next.skipSilence != prev.skipSilence) {
      await _apply(
        'skip silence',
        () => player.setSkipSilence(next.skipSilence),
      );
    }
    if (next.normalize != prev.normalize) {
      player.gainResolver ??= _gainResolver;
      await _apply('normalize', () => player.setNormalize(next.normalize));
    }
  }

  /// Applies a speed and/or pitch live (while a slider drags) without storing
  /// or emitting; [update] persists the final value.
  Future<void> preview({double? speed, double? pitch}) async {
    if (speed != null) {
      await _apply(
        'speed',
        () => player.setSpeed(TuningSettings.clampRate(speed)),
      );
    }
    if (pitch != null) {
      await _apply(
        'pitch',
        () => player.setPitch(TuningSettings.clampRate(pitch)),
      );
    }
  }

  Future<void> reset() => update(TuningSettings.defaults);

  void dispose() => _changes.close();

  TuningSettings _load() {
    try {
      return TuningSettings(
        speed: prefs.getDouble(speedKey) ?? 1.0,
        pitch: prefs.getDouble(pitchKey) ?? 1.0,
        skipSilence: prefs.getBool(skipSilenceKey) ?? false,
        normalize: prefs.getBool(normalizeKey) ?? false,
      ).clamped();
    } catch (e) {
      Diagnostics.log('tuning', 'saved settings unreadable: $e');
      return TuningSettings.defaults;
    }
  }

  Future<void> _save(TuningSettings s) async {
    try {
      await prefs.setDouble(speedKey, s.speed);
      await prefs.setDouble(pitchKey, s.pitch);
      await prefs.setBool(skipSilenceKey, s.skipSilence);
      await prefs.setBool(normalizeKey, s.normalize);
    } catch (e) {
      Diagnostics.log('tuning', 'save failed: $e');
    }
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(_settings);
  }

  Future<void> _apply(String what, Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      Diagnostics.log('tuning', 'set $what failed: $e');
    }
  }
}
