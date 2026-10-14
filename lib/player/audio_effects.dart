import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Equalizer and loudness settings (feature D).
class EqSettings {
  const EqSettings({
    required this.enabled,
    required this.preset,
    required this.bandGains,
    required this.loudnessDb,
  });

  final bool enabled;
  final String preset;
  final List<double> bandGains;
  final double loudnessDb;
}

/// The hardware equalizer's band layout, reported by the device.
class EqBands {
  const EqBands({
    required this.minDb,
    required this.maxDb,
    required this.centerHz,
  });

  final double minDb;
  final double maxDb;
  final List<double> centerHz;
}

/// Owns the just_audio pipeline that carries the equalizer and loudness
/// enhancer (feature D). The pipeline is created before the AudioPlayer, so
/// main() passes [pipeline] into the player and calls [attach] once.
/// Skeleton: the Wave 2 owner replaces the bodies.
class AudioEffects {
  AudioEffects(this.prefs);
  final SharedPreferences prefs;
  final AudioPipeline pipeline = AudioPipeline();

  EqSettings get settings => const EqSettings(
    enabled: false,
    preset: 'flat',
    bandGains: [],
    loudnessDb: 0,
  );
  Stream<EqSettings> get settingsStream => const Stream.empty();

  /// Null when the device exposes no equalizer yet, or at all.
  Future<EqBands?> bands() async => null;
  Future<void> attach(AudioPlayer player) async {}
  Future<void> update(EqSettings s) async {}
}
