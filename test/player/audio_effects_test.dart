import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/player/audio_effects.dart';

void main() {
  test('five-band resample returns the reference curve unchanged', () {
    expect(resampleCurve([4, 2, -1, 2, 4], 5), [4, 2, -1, 2, 4]);
  });

  test('resample keeps the curve ends at 6 and 10 bands', () {
    final six = resampleCurve([5, 3, 0, 0, 0], 6);
    expect(six, hasLength(6));
    expect(six.first, 5);
    expect(six.last, 0);

    final ten = resampleCurve([5, 3, 0, 0, 0], 10);
    expect(ten, hasLength(10));
    expect(ten.first, 5);
    expect(ten.last, 0);
    // Values fall monotonically from the bass end, like the reference.
    for (var i = 1; i < ten.length; i++) {
      expect(ten[i], lessThanOrEqualTo(ten[i - 1]));
    }
  });

  test('a single band reads the middle of the curve', () {
    expect(resampleCurve([0, 0, 6, 0, 0], 1), [6]);
    expect(resampleCurve([1, 2, 3], 0), isEmpty);
  });

  test('unknown preset ids and custom resolve to flat zeros', () {
    expect(presetGains('nope', 5), [0, 0, 0, 0, 0]);
    expect(presetGains(customPresetId, 6), everyElement(0));
  });

  test('clampGains keeps values inside the device range', () {
    expect(clampGains([-20, 3, 20], -15, 15), [-15, 3, 15]);
  });

  test('band labels read naturally', () {
    expect(formatBandLabel(60), '60 Hz');
    expect(formatBandLabel(1000), '1 kHz');
    expect(formatBandLabel(3500), '3.5 kHz');
    expect(formatBandLabel(14000), '14 kHz');
  });

  test('EqSettings round trips through JSON', () {
    const original = EqSettings(
      enabled: true,
      preset: 'custom',
      bandGains: [1.5, -2, 0, 3, 4],
      loudnessDb: 6,
    );
    final back = EqSettings.fromJson(original.toJson());
    expect(back.enabled, true);
    expect(back.preset, 'custom');
    expect(back.bandGains, [1.5, -2, 0, 3, 4]);
    expect(back.loudnessDb, 6);
  });

  test('a band-count change resets custom gains to zeros', () {
    const custom = EqSettings(
      enabled: true,
      preset: 'custom',
      bandGains: [1, 2, 3, 4, 5],
      loudnessDb: 0,
    );
    expect(custom.resolvedFor(5).bandGains, [1, 2, 3, 4, 5]);
    expect(custom.resolvedFor(10).bandGains, everyElement(0));
    expect(custom.resolvedFor(10).bandGains, hasLength(10));
  });

  test('a named preset is recomputed for a new band count', () {
    const bass = EqSettings(
      enabled: false,
      preset: 'bass',
      bandGains: [],
      loudnessDb: 0,
    );
    final resolved = bass.resolvedFor(10);
    expect(resolved.bandGains, resampleCurve([5, 3, 0, 0, 0], 10));
  });

  test('moving a slider switches the preset to custom', () {
    final rock = EqSettings.defaults.withPreset('rock', 5);
    final moved = rock.withBandGain(0, 7);
    expect(moved.preset, customPresetId);
    expect(moved.bandGains.first, 7);
    expect(rock.bandGains.first, 4, reason: 'original list is not mutated');
  });

  test('reset sets flat and zero loudness but keeps the switch', () {
    const s = EqSettings(
      enabled: true,
      preset: 'rock',
      bandGains: [4, 2, -1, 2, 4],
      loudnessDb: 8,
    );
    final r = s.reset(5);
    expect(r.enabled, true);
    expect(r.preset, flatPresetId);
    expect(r.bandGains, [0, 0, 0, 0, 0]);
    expect(r.loudnessDb, 0);
  });

  group('preferences', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('empty preferences give the defaults', () async {
      final prefs = await SharedPreferences.getInstance();
      final s = EqSettings.fromPrefs(prefs);
      expect(s.enabled, false);
      expect(s.preset, flatPresetId);
      expect(s.bandGains, isEmpty);
      expect(s.loudnessDb, 0);
    });

    test('unknown preset id falls back to flat', () async {
      SharedPreferences.setMockInitialValues({'eq_preset': 'vinyl'});
      final prefs = await SharedPreferences.getInstance();
      expect(EqSettings.fromPrefs(prefs).preset, flatPresetId);
    });

    test('corrupt gains fall back to defaults without throwing', () async {
      SharedPreferences.setMockInitialValues({
        'eq_enabled': true,
        'eq_gains': '{not json',
      });
      final prefs = await SharedPreferences.getInstance();
      final s = EqSettings.fromPrefs(prefs);
      expect(s.enabled, false);
      expect(s.bandGains, isEmpty);
    });

    test('stored values are read back', () async {
      SharedPreferences.setMockInitialValues({
        'eq_enabled': true,
        'eq_preset': 'pop',
        'eq_gains': '[-1.0,2.0,4.0,2.0,-1.0]',
        'eq_loudness_db': 3.5,
      });
      final prefs = await SharedPreferences.getInstance();
      final s = EqSettings.fromPrefs(prefs);
      expect(s.enabled, true);
      expect(s.preset, 'pop');
      expect(s.bandGains, [-1, 2, 4, 2, -1]);
      expect(s.loudnessDb, 3.5);
    });
  });

  test('no deck effects off Android, so the deck plays without them', () async {
    SharedPreferences.setMockInitialValues({});
    final effects = AudioEffects(await SharedPreferences.getInstance());
    expect(effects.buildDeckEffects(), isNull);
  });
}
