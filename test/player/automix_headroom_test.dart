import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/automix.dart';
import 'package:tg_music/player/mix_fx.dart';

MixAnalysis song({
  num bpm = 120,
  num beat = 500,
  num loud = -14,
  List<PhraseMark> phrases = const [],
}) => MixAnalysis(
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
  phrases: phrases,
  keyIndex: -1,
  keyConfidence: 0,
);

List<PhraseMark> phrasesOf(List<double> energies, {int step = 16000}) => [
  for (var i = 0; i < energies.length; i++)
    (startMs: i * step, energy: energies[i]),
];

void main() {
  // AM-05: the loudness trim must be able to lift back up after a quiet song.
  group('AM-05 trim chain', () {
    test('a held trim of 0.5 and a +6 dB plan trim gives back full level', () {
      final gain = chainedTrimGain(6, 0.5);
      expect(gain, closeTo(math.min(1.0, 0.5 * math.pow(10, 6 / 20)), 1e-9));
      expect(gain, closeTo(1.0, 0.01));
    });

    test('A -14 -> B -8 -> C -14 keeps C at full level, not 6 dB down', () {
      final heldForB = chainedTrimGain(-6, 1.0); // B is 6 dB louder than A
      expect(heldForB, closeTo(mixTrimGain(-6), 1e-9));
      final gainForC = chainedTrimGain(6, heldForB); // C is 6 dB quieter
      expect(gainForC, closeTo(1.0, 1e-3));
    });

    test('never above 1, and the -6 dB floor holds', () {
      expect(chainedTrimGain(6, 1.0), 1.0);
      expect(chainedTrimGain(6, 0.9), 1.0);
      expect(chainedTrimGain(-6, 0.5), closeTo(mixTrimGain(-6), 1e-9));
      expect(chainedTrimGain(-6, 1.0), closeTo(mixTrimGain(-6), 1e-9));
    });

    test('a plan trim of 0 keeps the held trim', () {
      expect(chainedTrimGain(0, 0.7), closeTo(0.7, 1e-9));
    });
  });

  // AM-11: the layered DJ bass swap must leave headroom (about -3 dB each).
  group('AM-11 layered headroom', () {
    test('DJ bass swap: both songs dip while layered, sum under 1.5', () {
      final outPhrases = phrasesOf([
        .9, .9, .9, .9, .9, .9, .9, .9, //
        .3, .3, .3, .3, .3, .3, .3,
      ]);
      final p = planTransition(
        song(phrases: outPhrases),
        song(phrases: phrasesOf([.3, .3, .9, .9])),
        style: MixStyle.dj,
      )!;
      expect(p.type, TransitionType.bassSwap);
      final tl = djTimeline(p);
      // Layered for the first bars, before the bass swap.
      final bar = (p.outBeatMs * 4).round();
      var worst = 0.0;
      for (var t = 0; t <= bar; t += 10) {
        final at = p.outStartMs + t;
        final o = tl.stateAt(MixSide.out, at)[FxParam.gain]!;
        final i = tl.stateAt(MixSide.inn, at)[FxParam.gain]!;
        worst = math.max(worst, o + i);
      }
      expect(worst, lessThan(1.5));
      expect(worst, greaterThan(1.4)); // still a real layered overlap
    });
  });
}
