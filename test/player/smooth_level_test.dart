import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/automix.dart';
import 'package:tg_music/player/mix_fx.dart';
import 'package:tg_music/player/mix_fx_math.dart';

MixAnalysis song({num bpm = 120, num beat = 500, num loud = -14}) =>
    MixAnalysis(
      bpm: bpm,
      bpmConfidence: 0.9,
      beatMs: beat,
      firstBeatMs: 0,
      startMs: 0,
      endMs: 240000,
      introEndMs: 8000,
      outroStartMs: 208000,
      loudnessDb: loud,
      durationMs: 240000,
      phrases: const [],
      keyIndex: -1,
      keyConfidence: 0,
    );

double db(double power) => 10 * math.log(power) / math.ln10;

/// The Smooth style's effect-gain levels over the overlap, 10 ms apart:
/// (out gain, in gain) from the timeline, in the way the native processor
/// evaluates them.
List<(double, double)> levels(TransitionPlan p) {
  final tl = buildMixTimeline(p);
  return [
    for (var t = 0; t <= p.mixMs; t += 10)
      (
        tl.stateAt(MixSide.out, p.outStartMs + t)[FxParam.gain]!,
        tl.stateAt(MixSide.inn, p.outStartMs + t)[FxParam.gain]!,
      ),
  ];
}

void main() {
  final plans = <String, TransitionPlan>{
    'bass swap 120/124': planTransition(song(), song(bpm: 124))!,
    'bass swap 100 bpm': planTransition(
      song(bpm: 100, beat: 600),
      song(bpm: 98, beat: 612),
    )!,
    'bass swap 150 bpm': planTransition(
      song(bpm: 150, beat: 400),
      song(bpm: 152, beat: 395),
    )!,
    'filter echo (tempos differ)': planTransition(song(), song(bpm: 90))!,
    'filter echo slow': planTransition(
      song(bpm: 70, beat: 857),
      song(bpm: 120),
    )!,
  };

  group('Smooth overlap keeps its level (different songs: sum of power)', () {
    for (final e in plans.entries) {
      test(e.key, () {
        final p = e.value;
        final lv = levels(p);
        var worst = double.infinity;
        for (final (o, i) in lv) {
          worst = math.min(worst, o * o + i * i);
        }
        // Never more than 1 dB under one full-level song.
        expect(db(worst), greaterThan(-1.0), reason: p.type.name);
        // The incoming song is at its final level by the end of the overlap
        // and the outgoing one is gone.
        expect(lv.last.$2, closeTo(1.0, 1e-9));
        expect(lv.last.$1, closeTo(0.0, 1e-9));
        // It never goes back down once it has been up (no dip and recover).
        var peak = 0.0;
        for (final (_, i) in lv) {
          expect(i, greaterThanOrEqualTo(peak - 1e-9));
          peak = math.max(peak, i);
        }
        // And the overlap does not bump by more than the layering (3 dB).
        var best = 0.0;
        for (final (o, i) in lv) {
          best = math.max(best, o * o + i * i);
        }
        expect(db(best), lessThan(3.2));
      });
    }
  });

  test('a filter-echo overlap with s-curves on both songs would dip', () {
    // The reason the crossfade of two different songs is equal-power: the
    // same overlap with s-curves on both gains loses ~2 dB mid-fade.
    double s(double t) => t * t * (3 - 2 * t);
    var worst = double.infinity;
    for (var k = 0; k <= 100; k++) {
      final t = k / 100;
      final o = 1 - s(t), i = 0.3 + 0.7 * s(t);
      worst = math.min(worst, o * o + i * i);
    }
    expect(db(worst), lessThan(-1.0));
  });

  test('equal-power shapes: out^2 + in^2 = 1 at every point', () {
    for (var k = 0; k <= 100; k++) {
      final t = k / 100;
      final i = MixFxMath.rampValue(FxParam.gain, FxShape.eqIn, 0, 1, t);
      final o = MixFxMath.rampValue(FxParam.gain, FxShape.eqOut, 1, 0, t);
      expect(o * o + i * i, closeTo(1.0, 1e-9));
    }
    // Monotonic, end points exact.
    expect(MixFxMath.rampValue(FxParam.gain, FxShape.eqIn, 0, 1, 0), 0);
    expect(MixFxMath.rampValue(FxParam.gain, FxShape.eqIn, 0, 1, 1), 1);
    expect(MixFxMath.rampValue(FxParam.gain, FxShape.eqOut, 1, 0, 1), 0);
  });

  test('stateAt and the native-mirror ramp agree on the equal-power fade', () {
    final p = plans['filter echo (tempos differ)']!;
    final tl = buildMixTimeline(p);
    final out = tl.batches
        .where((b) => b.side == MixSide.out)
        .expand((b) => b.steps.map((s) => (b.atMs, s)))
        .firstWhere((e) => e.$2.param == FxParam.gain);
    final step = out.$2;
    expect(step.shape, FxShape.eqOut);
    for (final f in [0.1, 0.25, 0.5, 0.9]) {
      final t = out.$1 + step.rampMs * f;
      expect(
        tl.stateAt(MixSide.out, t)[FxParam.gain],
        closeTo(MixFxMath.rampValue(FxParam.gain, step.shape, 1, 0, f), 1e-9),
      );
    }
  });

  group('deck -> main swap of the same song (sum of amplitude)', () {
    test('the linear 40 ms swap sums to the deck level at every point', () {
      for (final level in [1.0, 0.7]) {
        for (var ms = 0; ms <= AutoMix.handoffFadeMs; ms++) {
          final t = ms / AutoMix.handoffFadeMs;
          final main = MixFxMath.rampValue(
            FxParam.gain,
            FxShape.linear,
            0,
            level,
            t,
          );
          final deck = MixFxMath.rampValue(
            FxParam.gain,
            FxShape.linear,
            level,
            0,
            t,
          );
          expect(main + deck, closeTo(level, 1e-9));
        }
      }
    });

    test('aligned within the tolerance, the swap dips under 1 dB', () {
      // The copies are AutoMix.handoffAlignOkMs apart at worst. A comb
      // filter at the mid-fade: |0.5 + 0.5 e^{-jwd}| = |cos(w d / 2)|.
      // Checked at the bass fundamentals, where the song's energy is.
      const d = AutoMix.handoffAlignOkMs / 1000;
      for (final hz in [30.0, 40.0]) {
        final w = 2 * math.pi * hz;
        final amp = math.cos(w * d / 2).abs();
        expect(db(amp * amp), greaterThan(-1.0), reason: '$hz Hz');
      }
    });
  });
}
