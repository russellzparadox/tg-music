import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';

/// One named equalizer curve, defined by five reference points (low to high
/// frequency, in dB) that get resampled to the device's band count.
class EqPreset {
  const EqPreset(this.id, this.label, this.curve);

  final String id;
  final String label;

  /// Null for [customPresetId], which uses the stored gains instead.
  final List<double>? curve;
}

const customPresetId = 'custom';
const flatPresetId = 'flat';

/// Preset order matches the chip row on the equalizer screen.
const eqPresets = <EqPreset>[
  EqPreset(flatPresetId, 'Flat', [0, 0, 0, 0, 0]),
  EqPreset('bass', 'Bass boost', [5, 3, 0, 0, 0]),
  EqPreset('treble', 'Treble boost', [0, 0, 0, 3, 5]),
  EqPreset('vocal', 'Vocal', [-2, 0, 3, 3, 0]),
  EqPreset('rock', 'Rock', [4, 2, -1, 2, 4]),
  EqPreset('pop', 'Pop', [-1, 2, 4, 2, -1]),
  EqPreset('jazz', 'Jazz', [3, 1, -1, 1, 3]),
  EqPreset('classical', 'Classical', [3, 2, -1, 2, 3]),
  EqPreset(customPresetId, 'Custom', null),
];

/// Resamples a five-point curve to [bandCount] bands by linear interpolation
/// across the normalized frequency position. Does not clamp to the device.
List<double> resampleCurve(List<double> reference, int bandCount) {
  if (bandCount <= 0) return const [];
  final last = reference.length - 1;
  return List<double>.generate(bandCount, (i) {
    final position = bandCount == 1 ? 0.5 : i / (bandCount - 1);
    final x = position * last;
    final lo = x.floor();
    final hi = lo + 1 > last ? last : lo + 1;
    final t = x - lo;
    return reference[lo] * (1 - t) + reference[hi] * t;
  });
}

/// Gains for a named preset at [bandCount] bands. Unknown ids and "custom"
/// fall back to flat, because custom gains come from the stored settings.
List<double> presetGains(String presetId, int bandCount) {
  for (final preset in eqPresets) {
    if (preset.id == presetId && preset.curve != null) {
      return resampleCurve(preset.curve!, bandCount);
    }
  }
  return resampleCurve(eqPresets.first.curve!, bandCount);
}

/// Keeps each gain inside the range the hardware accepts.
List<double> clampGains(List<double> gains, double minDb, double maxDb) => [
  for (final g in gains) g.clamp(minDb, maxDb).toDouble(),
];

/// "60 Hz", "1 kHz", "3.5 kHz" for the band labels under the sliders.
String formatBandLabel(double hz) {
  if (hz < 1000) return '${hz.round()} Hz';
  final khz = hz / 1000;
  return '${khz == khz.roundToDouble() ? khz.round() : khz.toStringAsFixed(1)} kHz';
}

/// Equalizer and loudness settings (feature D).
class EqSettings {
  const EqSettings({
    required this.enabled,
    required this.preset,
    required this.bandGains,
    required this.loudnessDb,
  });

  /// Defaults used on first launch: equalizer off, flat, no loudness boost.
  static const defaults = EqSettings(
    enabled: false,
    preset: flatPresetId,
    bandGains: [],
    loudnessDb: 0,
  );

  static const _knownPresets = {
    flatPresetId, 'bass', 'treble', 'vocal', 'rock', 'pop', 'jazz',
    'classical', customPresetId, //
  };

  final bool enabled;
  final String preset;

  /// dB per band for the current device. Empty until the device reports its
  /// band count; see [resolvedFor].
  final List<double> bandGains;
  final double loudnessDb;

  /// Reads the four keys written by [save]. Anything unreadable falls back to
  /// [defaults] so a bad value can never stop playback.
  factory EqSettings.fromPrefs(SharedPreferences prefs) {
    try {
      final rawGains = prefs.getString('eq_gains');
      final gains = rawGains == null
          ? <double>[]
          : (jsonDecode(rawGains) as List)
                .map((e) => (e as num).toDouble())
                .toList();
      final preset = prefs.getString('eq_preset') ?? flatPresetId;
      return EqSettings(
        enabled: prefs.getBool('eq_enabled') ?? false,
        preset: _knownPresets.contains(preset) ? preset : flatPresetId,
        bandGains: gains,
        loudnessDb: (prefs.getDouble('eq_loudness_db') ?? 0)
            .clamp(0, 10)
            .toDouble(),
      );
    } catch (e) {
      Diagnostics.log(
        'equalizer',
        'stored settings unreadable, using defaults: $e',
      );
      return defaults;
    }
  }

  factory EqSettings.fromJson(Map<String, dynamic> json) {
    final preset = json['preset'] as String?;
    return EqSettings(
      enabled: json['enabled'] as bool? ?? false,
      preset: _knownPresets.contains(preset) ? preset! : flatPresetId,
      bandGains: [
        for (final g in (json['bandGains'] as List? ?? const []))
          (g as num).toDouble(),
      ],
      loudnessDb: (json['loudnessDb'] as num? ?? 0).toDouble(),
    );
  }

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'preset': preset,
    'bandGains': bandGains,
    'loudnessDb': loudnessDb,
  };

  EqSettings copyWith({
    bool? enabled,
    String? preset,
    List<double>? bandGains,
    double? loudnessDb,
  }) => EqSettings(
    enabled: enabled ?? this.enabled,
    preset: preset ?? this.preset,
    bandGains: bandGains ?? this.bandGains,
    loudnessDb: loudnessDb ?? this.loudnessDb,
  );

  /// Gains for a device with [bandCount] bands. A band-count change resets
  /// custom gains to zeros, because they belong to the old band layout; a
  /// named preset is simply recomputed for the new count.
  EqSettings resolvedFor(int bandCount) {
    if (bandGains.length == bandCount) return this;
    final gains = preset == customPresetId
        ? List<double>.filled(bandCount, 0)
        : presetGains(preset, bandCount);
    return copyWith(bandGains: gains);
  }

  /// Selecting a preset keeps the custom gains untouched for the Custom chip.
  EqSettings withPreset(String id, int bandCount) => copyWith(
    preset: id,
    bandGains: id == customPresetId ? null : presetGains(id, bandCount),
  );

  /// Moving one slider always turns the preset into Custom.
  EqSettings withBandGain(int index, double db) {
    final gains = List<double>.of(bandGains);
    gains[index] = db;
    return copyWith(preset: customPresetId, bandGains: gains);
  }

  /// Flat curve, no loudness boost. Keeps the enabled switch as it is.
  EqSettings reset(int bandCount) => copyWith(
    preset: flatPresetId,
    bandGains: List<double>.filled(bandCount, 0),
    loudnessDb: 0,
  );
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
///
/// Effect parameters only exist once the platform player is created (the first
/// source loads), so band data is fetched lazily and the player is never
/// blocked on it. Off Android there are no effects and every call is a no-op.
class AudioEffects {
  AudioEffects(this.prefs)
    : _eq = Platform.isAndroid ? AndroidEqualizer() : null,
      _loud = Platform.isAndroid ? AndroidLoudnessEnhancer() : null {
    pipeline = AudioPipeline(
      androidAudioEffects: [if (_eq != null) _eq, if (_loud != null) _loud],
    );
    _settings = EqSettings.fromPrefs(prefs);
  }

  final SharedPreferences prefs;
  final AndroidEqualizer? _eq;
  final AndroidLoudnessEnhancer? _loud;
  late final AudioPipeline pipeline;

  late EqSettings _settings;
  final _settingsController = StreamController<EqSettings>.broadcast();
  AndroidEqualizerParameters? _params;
  bool _playerReady = false;

  EqSettings get settings => _settings;
  Stream<EqSettings> get settingsStream => _settingsController.stream;

  /// True on Android before the first track has loaded, when the band layout
  /// is not known yet. The screen uses this to say "play a song" rather than
  /// "not available on this device".
  bool get bandsPending => _eq != null && !_playerReady;

  /// Null when the device exposes no equalizer, or while [bandsPending].
  Future<EqBands?> bands() async {
    final params = await _loadParameters();
    if (params == null) return null;
    return EqBands(
      minDb: params.minDecibels,
      maxDb: params.maxDecibels,
      centerHz: [for (final b in params.bands) b.centerFrequency],
    );
  }

  Future<void> attach(AudioPlayer player) async {
    // The platform effects are created with the player's first source, so
    // apply settings then, and again whenever the audio session changes
    // (just_audio rebuilds effects on a new session id).
    unawaited(
      player.processingStateStream
          .firstWhere((s) => s != ProcessingState.idle)
          .then((_) {
            _playerReady = true;
            return _apply();
          })
          .catchError((Object e) {
            Diagnostics.log('equalizer', 'player never became ready: $e');
          }),
    );
    player.androidAudioSessionIdStream.listen((_) => _apply());
  }

  /// Applies [s] to the audio output and notifies listeners, without saving.
  /// The equalizer screen calls this while a slider is moving.
  Future<void> apply(EqSettings s) async {
    _settings = s;
    _settingsController.add(s);
    await _apply();
  }

  /// Applies [s] and saves it, so it survives an app restart.
  Future<void> update(EqSettings s) async {
    await apply(s);
    await _save(_settings);
  }

  Future<AndroidEqualizerParameters?> _loadParameters() async {
    final eq = _eq;
    if (eq == null || !_playerReady) return null;
    if (_params != null) return _params;
    try {
      _params = await eq.parameters.timeout(const Duration(seconds: 3));
      return _params;
    } catch (e) {
      Diagnostics.log('equalizer', 'equalizer parameters unavailable: $e');
      return null;
    }
  }

  Future<void> _apply() async {
    final eq = _eq;
    final loud = _loud;
    if (eq == null || loud == null) return;
    try {
      await eq.setEnabled(_settings.enabled);
      final params = await _loadParameters();
      if (params != null) {
        final count = params.bands.length;
        _settings = _settings.resolvedFor(count);
        final gains = clampGains(
          _settings.bandGains,
          params.minDecibels,
          params.maxDecibels,
        );
        for (var i = 0; i < count && i < gains.length; i++) {
          await params.bands[i].setGain(gains[i]);
        }
      }
      await loud.setEnabled(_settings.enabled && _settings.loudnessDb > 0);
      await loud.setTargetGain(_settings.loudnessDb);
    } catch (e) {
      // Devices without effects must not break playback; log and carry on.
      Diagnostics.log('equalizer', 'could not apply equalizer: $e');
    }
  }

  Future<void> _save(EqSettings s) async {
    try {
      await prefs.setBool('eq_enabled', s.enabled);
      await prefs.setString('eq_preset', s.preset);
      await prefs.setString('eq_gains', jsonEncode(s.bandGains));
      await prefs.setDouble('eq_loudness_db', s.loudnessDb);
    } catch (e) {
      Diagnostics.log('equalizer', 'could not save equalizer settings: $e');
    }
  }
}
