import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/playback_tuning.dart';
import 'package:tg_music/player/player_service.dart';

/// Records every tuning call; can be told to fail like an unsupported pitch.
class _RecordingPlayer extends Fake implements PlayerService {
  final calls = <String>[];
  bool failPitch = false;

  @override
  GainResolver? gainResolver;

  @override
  Future<void> setSpeed(double v) async => calls.add('speed $v');
  @override
  Future<void> setPitch(double v) async {
    calls.add('pitch $v');
    if (failPitch) throw UnsupportedError('pitch');
  }

  @override
  Future<void> setSkipSilence(bool on) async => calls.add('skip $on');
  @override
  Future<void> setNormalize(bool on) async => calls.add('normalize $on');
}

Future<double?> _noGain(Track t) async => null;

void main() {
  late SharedPreferences prefs;
  late _RecordingPlayer player;

  Future<PlaybackTuning> make([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    prefs = await SharedPreferences.getInstance();
    player = _RecordingPlayer();
    return PlaybackTuning(prefs, player, gainResolver: _noGain);
  }

  test('settings equality and isDefault', () {
    expect(const TuningSettings(), TuningSettings.defaults);
    expect(TuningSettings.defaults.isDefault, isTrue);
    expect(const TuningSettings(speed: 1.5).isDefault, isFalse);
    expect(
      const TuningSettings(normalize: true),
      TuningSettings.defaults.copyWith(normalize: true),
    );
    expect(
      const TuningSettings(pitch: 1.2).hashCode,
      const TuningSettings(pitch: 1.2).hashCode,
    );
  });

  test(
    'applySaved loads clamped values, sets the resolver, applies all',
    () async {
      final tuning = await make({
        PlaybackTuning.speedKey: 5.0,
        PlaybackTuning.pitchKey: 0.1,
        PlaybackTuning.skipSilenceKey: true,
        PlaybackTuning.normalizeKey: true,
      });
      await tuning.applySaved();
      expect(
        tuning.settings,
        const TuningSettings(
          speed: 2.0,
          pitch: 0.5,
          skipSilence: true,
          normalize: true,
        ),
      );
      expect(player.gainResolver, isNotNull);
      expect(player.calls, [
        'speed 2.0',
        'pitch 0.5',
        'skip true',
        'normalize true',
      ]);
    },
  );

  test('applySaved with nothing saved applies defaults', () async {
    final tuning = await make();
    await tuning.applySaved();
    expect(tuning.settings, TuningSettings.defaults);
    expect(player.calls, [
      'speed 1.0',
      'pitch 1.0',
      'skip false',
      'normalize false',
    ]);
    expect(player.gainResolver, isNotNull);
  });

  test('update clamps, persists, emits and forwards only changes', () async {
    final tuning = await make();
    await tuning.applySaved();
    player.calls.clear();
    final emitted = <TuningSettings>[];
    final sub = tuning.stream.listen(emitted.add);

    await tuning.update(const TuningSettings(speed: 3.0));
    expect(tuning.settings.speed, 2.0);
    expect(player.calls, ['speed 2.0']);
    expect(prefs.getDouble(PlaybackTuning.speedKey), 2.0);

    player.calls.clear();
    await tuning.update(tuning.settings.copyWith(skipSilence: true));
    expect(player.calls, ['skip true']);
    expect(prefs.getBool(PlaybackTuning.skipSilenceKey), isTrue);

    await Future<void>.delayed(Duration.zero);
    expect(emitted.length, 2);
    expect(emitted.last.skipSilence, isTrue);
    await sub.cancel();
  });

  test('platform failures are swallowed', () async {
    final tuning = await make();
    player.failPitch = true;
    await tuning.applySaved();
    await tuning.update(const TuningSettings(pitch: 1.5, normalize: true));
    expect(tuning.settings.pitch, 1.5);
    expect(player.calls, contains('normalize true'));
    expect(prefs.getDouble(PlaybackTuning.pitchKey), 1.5);
  });

  test('reset returns to defaults and forwards the changed fields', () async {
    final tuning = await make({PlaybackTuning.speedKey: 1.5});
    await tuning.applySaved();
    player.calls.clear();
    await tuning.reset();
    expect(tuning.settings, TuningSettings.defaults);
    expect(player.calls, ['speed 1.0']);
    expect(prefs.getDouble(PlaybackTuning.speedKey), 1.0);
  });

  test('preview applies without storing or emitting', () async {
    final tuning = await make();
    await tuning.applySaved();
    player.calls.clear();
    await tuning.preview(speed: 1.3, pitch: 9);
    expect(player.calls, ['speed 1.3', 'pitch 2.0']);
    expect(tuning.settings, TuningSettings.defaults);
    expect(prefs.getDouble(PlaybackTuning.speedKey), isNull);
  });
}
