import 'package:shared_preferences/shared_preferences.dart';

import 'player_service.dart';

// Skeleton (P0a). Package G replaces the bodies.

class TuningSettings {
  const TuningSettings({this.speed = 1.0, this.pitch = 1.0, this.skipSilence = false, this.normalize = false});
  final double speed, pitch;
  final bool skipSilence, normalize;
  static const defaults = TuningSettings();
  bool get isDefault => this == defaults;

  TuningSettings copyWith({double? speed, double? pitch, bool? skipSilence, bool? normalize}) =>
      TuningSettings(
        speed: speed ?? this.speed,
        pitch: pitch ?? this.pitch,
        skipSilence: skipSilence ?? this.skipSilence,
        normalize: normalize ?? this.normalize,
      );

  @override
  bool operator ==(Object other) =>
      other is TuningSettings &&
      other.speed == speed &&
      other.pitch == pitch &&
      other.skipSilence == skipSilence &&
      other.normalize == normalize;

  @override
  int get hashCode => Object.hash(speed, pitch, skipSilence, normalize);
}

class PlaybackTuning {
  PlaybackTuning(this.prefs, this.player);
  final SharedPreferences prefs;
  final PlayerService player;

  TuningSettings get settings => TuningSettings.defaults;
  Stream<TuningSettings> get stream => const Stream<TuningSettings>.empty();

  /// Called once from main, before any track loads.
  Future<void> applySaved() async {}
  Future<void> update(TuningSettings s) async {}
  Future<void> reset() async {}
}
