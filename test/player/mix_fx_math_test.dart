import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/mix_fx.dart';
import 'package:tg_music/player/mix_fx_math.dart';

const double fs = 48000;

/// Steady-state gain in dB of [sim] for a sine at [hz].
double measureDb(MixFxSim sim, double hz) {
  var peak = 0.0;
  const n = 48000;
  for (var i = 0; i < n; i++) {
    final y = sim.process(math.sin(2 * math.pi * hz * i / fs));
    if (i > n ~/ 2) peak = math.max(peak, y.abs());
  }
  return 20 * math.log(peak) / math.ln10;
}

void main() {
  test('high-pass 800 Hz: kills 50 Hz, passes 5 kHz', () {
    final hp = Biquad.highPass(800, fs);
    expect(hp.magnitudeDb(50, fs), lessThan(-20));
    expect(hp.magnitudeDb(5000, fs).abs(), lessThan(1));
    expect(hp.magnitudeDb(800, fs), closeTo(-3.0, 0.2));
    final sim = MixFxSim(fs)..automate(FxParam.lowCutHz, 800);
    expect(measureDb(sim, 50), lessThan(-20));
    expect(
      measureDb(MixFxSim(fs)..automate(FxParam.lowCutHz, 800), 5000).abs(),
      lessThan(1),
    );
  });

  test('low-pass mirror: kills 15 kHz at 1 kHz cutoff, passes 100 Hz', () {
    final lp = Biquad.lowPass(1000, fs);
    expect(lp.magnitudeDb(15000, fs), lessThan(-20));
    expect(lp.magnitudeDb(100, fs).abs(), lessThan(1));
    final sim = MixFxSim(fs)..automate(FxParam.highCutHz, 1000);
    expect(measureDb(sim, 15000), lessThan(-20));
  });

  test('low shelf -40 dB: about -38..-40 at 40 Hz, ~0 at 2 kHz', () {
    final sh = Biquad.lowShelf(150, -40, fs);
    expect(sh.magnitudeDb(40, fs), inInclusiveRange(-40.5, -37.5));
    expect(sh.magnitudeDb(2000, fs).abs(), lessThan(1));
    final sim = MixFxSim(fs)..automate(FxParam.bassDb, -40);
    expect(measureDb(sim, 40), inInclusiveRange(-40.5, -37.0));
  });

  test('neutral sim is transparent', () {
    final sim = MixFxSim(fs);
    for (var i = 0; i < 1000; i++) {
      final x = math.sin(i * 0.1);
      expect(sim.process(x), x);
    }
  });

  test('ramp continuity: no per-sample jump above the expected step', () {
    final sim = MixFxSim(fs)..automate(FxParam.gain, 0, rampMs: 100);
    var prev = 1.0;
    final step = 1 / (0.1 * fs);
    for (var i = 0; i < 0.1 * fs + 10; i++) {
      final g = sim.process(1);
      expect((g - prev).abs(), lessThanOrEqualTo(step * 1.001 + 1e-12));
      prev = g;
    }
    expect(prev, closeTo(0, 1e-9));
  });

  test('filter sweep output has no clicks', () {
    final sim = MixFxSim(fs)
      ..automate(FxParam.lowCutHz, 1200, rampMs: 500, shape: FxShape.exp);
    var prev = 0.0, worst = 0.0;
    for (var i = 0; i < fs; i++) {
      final y = sim.process(0.5 * math.sin(2 * math.pi * 200 * i / fs));
      worst = math.max(worst, (y - prev).abs());
      prev = y;
    }
    // A 200 Hz sine of amplitude 0.5 moves at most ~0.013 per sample.
    expect(worst, lessThan(0.05));
  });

  test('exp ramp of a cutoff is monotonic and linear in log space', () {
    var prev = 20.0;
    const n = 1000;
    for (var i = 1; i <= n; i++) {
      final v = MixFxMath.rampValue(
        FxParam.lowCutHz,
        FxShape.exp,
        20,
        1200,
        i / n,
      );
      expect(v, greaterThanOrEqualTo(prev));
      prev = v;
      final expected = math.log(20) + (math.log(1200) - math.log(20)) * i / n;
      expect(math.log(v), closeTo(expected, 1e-9));
    }
    expect(prev, 1200);
  });

  test('sCurve is monotonic and step holds then jumps', () {
    var prev = 0.0;
    for (var i = 1; i <= 100; i++) {
      final v = MixFxMath.rampValue(
        FxParam.gain,
        FxShape.sCurve,
        0,
        1,
        i / 100,
      );
      expect(v, greaterThanOrEqualTo(prev));
      prev = v;
    }
    expect(MixFxMath.rampValue(FxParam.bassDb, FxShape.step, 0, -40, 0.5), 0);
    expect(MixFxMath.rampValue(FxParam.bassDb, FxShape.step, 0, -40, 1), -40);
  });

  test('echo impulse response decays by 0.45 per repeat', () {
    final sim = MixFxSim(fs)
      ..automate(FxParam.echoMs, 10)
      ..automate(FxParam.echoWet, 0.5);
    const d = 480;
    final out = <double>[
      for (var i = 0; i < d * 5 + 1; i++) sim.process(i == 0 ? 1 : 0),
    ];
    expect(out[0], 1);
    // Each repeat k is wet * 0.45^(k-1).
    for (var k = 1; k <= 4; k++) {
      expect(out[k * d], closeTo(0.5 * math.pow(0.45, k - 1), 1e-9));
    }
    expect(out[d * 2] / out[d], closeTo(0.45, 1e-9));
  });

  test('RecordingMixFx records calls in order', () async {
    final fx = RecordingMixFx();
    await fx.automate('a', [const FxStep(FxParam.gain, 0, rampMs: 100)]);
    await fx.reset('a');
    expect(fx.calls.length, 2);
    expect(fx.steps('a').single.param, FxParam.gain);
    expect(fx.resets().single.rampMs, 150);
    expect(fx.resets().single.atNextTrack, isFalse);
    await MixFx().automate(null, [const FxStep(FxParam.gain, 0)]);
  });

  test('MixFx.reset sends atNextTrack only when asked', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final sent = <Map<Object?, Object?>>[];
    const channel = MethodChannel('test.mixfx');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'reset');
          sent.add(call.arguments as Map<Object?, Object?>);
          return null;
        });
    final fx = MixFx(channel: channel);
    await fx.reset('a');
    await fx.reset('a', rampMs: 400, atNextTrack: true);
    expect(sent[0], {'id': 'a', 'rampMs': 150});
    expect(sent[1], {'id': 'a', 'rampMs': 400, 'atNextTrack': true});
  });
}
