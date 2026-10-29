import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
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

enum EqBandsPhase {
  /// Android, but no track has loaded yet, so the device has not created the
  /// equalizer. Resolves on its own once playback starts.
  waitingForAudio,

  /// Not Android, the device has no equalizer, or it did not report bands.
  unavailable,

  /// [EqBandsStatus.bands] is set and the sliders can be shown.
  ready,
}

class EqBandsStatus {
  const EqBandsStatus(this.phase, [this.bands]);

  final EqBandsPhase phase;
  final EqBands? bands;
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
  final _bandsController = StreamController<EqBandsStatus>.broadcast();
  late EqBandsStatus _bandsStatus = _eq == null
      ? const EqBandsStatus(EqBandsPhase.unavailable)
      : const EqBandsStatus(EqBandsPhase.waitingForAudio);
  AndroidEqualizerParameters? _params;
  bool _playerReady = false;
  bool _watchingForParams = false;
  int? _sessionId;

  EqSettings get settings => _settings;
  Stream<EqSettings> get settingsStream => _settingsController.stream;

  /// What the screen should show about the band layout right now.
  EqBandsStatus get bandsStatus => _bandsStatus;

  /// Every later change to [bandsStatus], without replaying the current one.
  Stream<EqBandsStatus> get bandsChanges => _bandsController.stream;

  /// Emits the current [bandsStatus] to each new listener, then every change.
  Stream<EqBandsStatus> get bandsStream => Stream.multi((controller) {
    controller.add(_bandsStatus);
    final sub = _bandsController.stream.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
    );
    controller.onCancel = sub.cancel;
  });

  /// Null when the device exposes no equalizer, or while the player has not
  /// loaded anything yet (see [bandsStatus] for which one it is).
  Future<EqBands?> bands() async {
    await _loadParameters();
    return _bandsStatus.bands;
  }

  /// Asks the device for band data again. The screen calls this when it opens,
  /// so a track loaded since the last visit is picked up at once.
  Future<void> refreshBands() async {
    await _loadParameters();
  }

  Future<void> attach(AudioPlayer player) async {
    // The platform effects are created with the player's first source, so
    // apply settings then. Loading a later track or failing to load one does
    // not rebuild them, but a retry is cheap, so each active state re-checks
    // the band data while it is still missing.
    player.processingStateStream.listen((state) {
      if (state == ProcessingState.idle) return;
      if (!_playerReady) {
        _playerReady = true;
        unawaited(_apply());
      } else {
        unawaited(_loadParameters());
      }
    });
    // just_audio rebuilds effects on a new session id, so re-apply the saved
    // gains each time one arrives, and tell the system the session is open so
    // other equalizer apps can see it.
    player.androidAudioSessionIdStream.listen((id) {
      if (id == null) return;
      final previous = _sessionId;
      if (id != previous) {
        _sessionId = id;
        if (previous != null) unawaited(_fx('closeSession', previous));
        unawaited(_fx('openSession', id));
      }
      unawaited(_apply());
    });
    // Effects that were rebuilt while paused get their gains once playback
    // actually starts, which is the moment the output really uses them.
    player.playingStream.listen((playing) {
      if (playing) unawaited(_apply());
    });
  }

  /// Re-sends the full settings to the platform. Called by the streams above;
  /// safe to call at any time.
  Future<void> reapply() => _apply();

  /// Effects for one AutoMix deck, or null off Android. Each player needs its
  /// own effect objects, so the deck cannot share this pipeline.
  DeckAudioEffects? buildDeckEffects() =>
      Platform.isAndroid ? DeckAudioEffects(() => _settings) : null;

  /// Opens the system equalizer panel for the current audio session. Returns
  /// false when there is no session yet or no app on the phone handles it.
  Future<bool> showSystemPanel() async {
    final id = _sessionId;
    if (id == null) return false;
    return _fx('showSystemPanel', id);
  }

  /// The session id the equalizer is attached to, null before playback starts.
  int? get audioSessionId => _sessionId;

  static const _fxChannel = MethodChannel('com.amirhosin.tg_music/audio_fx');

  Future<bool> _fx(String method, int sessionId) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _fxChannel.invokeMethod<bool>(method, {
            'sessionId': sessionId,
          }) ??
          false;
    } catch (e) {
      Diagnostics.log('equalizer', '$method failed for session $sessionId: $e');
      return false;
    }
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

  /// Fetches the band layout once the player exists and publishes the result
  /// as [bandsStatus]. Safe to call often: it returns the cached parameters
  /// after the first success, and failures are retried by the next call.
  Future<AndroidEqualizerParameters?> _loadParameters() async {
    final eq = _eq;
    if (eq == null) {
      _setBands(const EqBandsStatus(EqBandsPhase.unavailable));
      return null;
    }
    if (!_playerReady) {
      _setBands(const EqBandsStatus(EqBandsPhase.waitingForAudio));
      return null;
    }
    if (_params != null) return _params;
    try {
      // The completer only finishes once the effect is attached to the
      // platform player, so bound the wait rather than hang the screen.
      final params = await eq.parameters.timeout(const Duration(seconds: 3));
      if (params.bands.isEmpty) {
        throw StateError('device reported no equalizer bands');
      }
      _params = params;
      _setBands(
        EqBandsStatus(
          EqBandsPhase.ready,
          EqBands(
            minDb: params.minDecibels,
            maxDb: params.maxDecibels,
            centerHz: [for (final b in params.bands) b.centerFrequency],
          ),
        ),
      );
      // Settings may have been saved before the bands were known; apply them
      // now that the band count is available.
      unawaited(_apply());
      return params;
    } catch (e) {
      Diagnostics.log('equalizer', 'equalizer parameters unavailable: $e');
      _setBands(const EqBandsStatus(EqBandsPhase.unavailable));
      _retryWhenParamsArrive(eq);
      return null;
    }
  }

  /// If the device answers late, pick the bands up as soon as it does, without
  /// waiting for the user to reopen the screen.
  void _retryWhenParamsArrive(AndroidEqualizer eq) {
    if (_watchingForParams) return;
    _watchingForParams = true;
    eq.parameters.then((_) {
      _watchingForParams = false;
      unawaited(_loadParameters());
    });
  }

  void _setBands(EqBandsStatus next) {
    final unchanged =
        next.phase == _bandsStatus.phase &&
        identical(next.bands, _bandsStatus.bands);
    if (unchanged) return;
    _bandsStatus = next;
    if (!_bandsController.isClosed) _bandsController.add(next);
  }

  /// Every apply runs after the previous one finishes, so two calls never
  /// interleave their platform messages.
  Future<void> _queue = Future<void>.value();

  Future<void> _apply() {
    final run = _queue.then((_) => _applyNow());
    _queue = run.catchError((Object _) {});
    return run;
  }

  Future<void> _applyNow() async {
    final eq = _eq;
    final loud = _loud;
    if (eq == null || loud == null) return;
    try {
      await eq.setEnabled(_settings.enabled);
      var params = await _loadParameters();
      // Band data can lag the first source by a moment. Once the player is
      // up it should arrive, so give it a few short retries.
      for (
        var attempt = 1;
        params == null && _playerReady && attempt <= 3;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        params = await _loadParameters();
      }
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
      await loud.setTargetGain(_settings.loudnessDb);
      await loud.setEnabled(_settings.enabled && _settings.loudnessDb > 0);
      Diagnostics.log(
        'equalizer',
        'applied session=$_sessionId bands=${params?.bands.length ?? 0} '
            'enabled=${_settings.enabled} loudness=${_settings.loudnessDb}',
      );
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

/// The equalizer and loudness enhancer of one AutoMix deck. It has its own
/// pipeline and copies the user's settings when [applyCurrent] runs, so the
/// incoming song already has the EQ when the hand-off swaps players.
class DeckAudioEffects {
  DeckAudioEffects(this._settingsOf)
    : _eq = AndroidEqualizer(),
      _loud = AndroidLoudnessEnhancer() {
    pipeline = AudioPipeline(androidAudioEffects: [_eq, _loud]);
  }

  final EqSettings Function() _settingsOf;
  final AndroidEqualizer _eq;
  final AndroidLoudnessEnhancer _loud;
  late final AudioPipeline pipeline;

  /// Call after the deck's first source has loaded. If the band data does not
  /// arrive in time, the deck plays with its equalizer off and the failure is
  /// logged, so the mix still happens.
  Future<void> applyCurrent() async {
    final settings = _settingsOf();
    try {
      final params = await _eq.parameters.timeout(const Duration(seconds: 3));
      final count = params.bands.length;
      if (count == 0) throw StateError('device reported no equalizer bands');
      final gains = clampGains(
        settings.resolvedFor(count).bandGains,
        params.minDecibels,
        params.maxDecibels,
      );
      for (var i = 0; i < count && i < gains.length; i++) {
        await params.bands[i].setGain(gains[i]);
      }
      await _loud.setTargetGain(settings.loudnessDb);
      await _loud.setEnabled(settings.enabled && settings.loudnessDb > 0);
      await _eq.setEnabled(settings.enabled);
    } catch (e) {
      Diagnostics.log('mix', 'deck equalizer unavailable, deck plays flat: $e');
      try {
        await _eq.setEnabled(false);
        await _loud.setEnabled(false);
      } catch (_) {}
    }
  }
}
