import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/automix.dart';

MixAnalysis a({
  num bpm = 120,
  num conf = 0.9,
  num beat = 500,
  num dur = 240000,
  num intro = 8000,
  num outro = 208000,
  num start = 0,
  num loud = -14,
  List<PhraseMark> phrases = const [],
  int key = -1,
  num keyConf = 0,
}) => MixAnalysis(
  bpm: bpm,
  bpmConfidence: conf,
  beatMs: beat,
  firstBeatMs: 0,
  startMs: start,
  endMs: dur,
  introEndMs: intro,
  outroStartMs: outro,
  loudnessDb: loud,
  durationMs: dur,
  phrases: phrases,
  keyIndex: key,
  keyConfidence: keyConf,
);

List<PhraseMark> ph(List<double> energies, {int step = 16000}) => [
  for (var i = 0; i < energies.length; i++)
    (startMs: i * step, energy: energies[i]),
];

void main() {
  group('smooth plan', () {
    test('compatible BPM: 8 bars, speed matched, ramp back', () {
      final p = planTransition(a(bpm: 120), a(bpm: 124))!;
      expect(p.tempoMatched, isTrue);
      expect(p.mixMs, 16000); // 32 beats of 500 ms
      expect(p.speed, closeTo(120 / 124, 1e-9));
      expect(p.rampBackMs, 16000 * 1); // 8 bars of the incoming grid
      expect(p.outStartMs, 208000);
      expect(p.midSong, isFalse);
    });

    test('half and double tempo fold', () {
      final dbl = planTransition(a(bpm: 120), a(bpm: 60, beat: 1000))!;
      expect(dbl.tempoMatched, isTrue);
      expect(dbl.speed, closeTo(1.0, 1e-9));
      final half = planTransition(a(bpm: 64), a(bpm: 128))!;
      expect(half.speed, closeTo(1.0, 1e-9));
      final near = planTransition(a(bpm: 130), a(bpm: 64))!;
      expect(near.speed, closeTo(130 / 128, 1e-9));
    });

    test('incompatible BPM: shorter mix, speed 1', () {
      final p = planTransition(a(bpm: 120), a(bpm: 140))!;
      expect(p.tempoMatched, isFalse);
      expect(p.speed, 1.0);
      expect(p.rampBackMs, 0);
      expect(p.mixMs, 8000 < 6000 ? 6000 : 8000); // 16 beats
    });

    test('low confidence behaves like incompatible', () {
      final p = planTransition(a(conf: 0.2), a())!;
      expect(p.tempoMatched, isFalse);
      expect(p.speed, 1.0);
      expect(p.mixMs, 8000);
    });

    test('short outro: exit is endMs minus the mix, on a beat', () {
      final p = planTransition(a(outro: 235000), a())!;
      expect(p.outStartMs, 240000 - 16000);
      expect(p.outStartMs % 500, 0);
    });

    test('long intro: entry skips ahead but never more than 30 s', () {
      final p = planTransition(a(), a(intro: 50000))!;
      expect(p.inStartMs, greaterThan(0));
      expect(p.inStartMs, lessThanOrEqualTo(30000));
      expect(p.inStartMs % 2000, 0); // a bar
      final q = planTransition(a(), a(intro: 100000))!;
      expect(q.inStartMs, lessThanOrEqualTo(30000));
    });

    test('mix is clamped to 6-20 s and 25 % of the shorter song', () {
      expect(
        planTransition(a(bpm: 200, beat: 300), a(bpm: 200, beat: 300))!.mixMs,
        9600,
      );
      expect(
        planTransition(a(bpm: 60, beat: 1000), a(bpm: 60, beat: 1000))!.mixMs,
        20000,
      );
      final short = planTransition(a(dur: 40000, outro: 30000), a())!;
      expect(short.mixMs, 10000);
      expect(planTransition(a(dur: 4000, outro: 3000), a()), isNull);
    });

    test('loudness trim is within +-6 dB', () {
      expect(planTransition(a(loud: -8), a(loud: -20))!.trimDb, 6);
      expect(planTransition(a(loud: -20), a(loud: -8))!.trimDb, -6);
    });
  });

  group('curves', () {
    test('outgoing holds 25 % then equal-power', () {
      expect(mixOutVolume(0), 1);
      expect(mixOutVolume(0.25), 1);
      expect(mixOutVolume(1), closeTo(0, 1e-9));
      expect(mixInVolume(0), 0);
      expect(mixInVolume(1), closeTo(1, 1e-9));
      for (final t in [0.4, 0.6, 0.9]) {
        final o = mixOutVolume(t), i = mixInVolume(t);
        expect(o, lessThanOrEqualTo(1));
        expect(i, greaterThan(0));
      }
    });

    test('speed ramps back to 1 and the nudge is bounded', () {
      final p = planTransition(a(bpm: 120), a(bpm: 126))!;
      expect(mixSpeedAfter(p, 0), p.speed);
      expect(
        mixSpeedAfter(p, p.rampBackMs / 2),
        closeTo((p.speed + 1) / 2, 1e-9),
      );
      expect(mixSpeedAfter(p, p.rampBackMs), 1.0);
      expect(driftNudge(30), 1.0);
      expect(driftNudge(100), lessThan(1.0));
      expect(driftNudge(-100), greaterThan(1.0));
      expect(driftNudge(100000), closeTo(0.98, 1e-9));
      expect(mixTrimGain(6), 1.0);
      expect(mixTrimGain(-6), closeTo(0.501, 1e-3));
    });
  });

  group('keys', () {
    test('camelot compatibility', () {
      expect(keysCompatible(0, 0), isTrue); // same
      expect(keysCompatible(0, 7), isTrue); // C -> G, one step
      expect(keysCompatible(0, 21), isTrue); // C major / A minor
      expect(keysCompatible(0, 1), isFalse);
      expect(keysCompatible(0, 12), isFalse); // C major / C minor
      expect(keysCompatible(-1, 0), isFalse);
    });
  });

  group('DJ plan', () {
    final outPhrases = ph([
      .9,
      .9,
      .9,
      .9,
      .9,
      .9,
      .9,
      .9,
      .3,
      .3,
      .3,
      .3,
      .3,
      .3,
      .3,
    ]);

    test('exits at an energy drop and enters the incoming start', () {
      final out = a(phrases: outPhrases);
      final inn = a(phrases: ph([.3, .3, .9, .9]));
      final p = planTransition(out, inn, style: MixStyle.dj)!;
      expect(p.midSong, isTrue);
      expect(p.outStartMs, 128000);
      expect(p.inStartMs, 0);
      expect(p.outStartMs + p.mixMs, lessThanOrEqualTo(240000));
    });

    test('enters at the chorus when the outgoing energy is high', () {
      final out = a(phrases: ph(List.filled(15, 0.9)));
      final inn = a(phrases: ph([.2, .2, .9, .9]));
      final p = planTransition(out, inn, style: MixStyle.dj)!;
      expect(p.midSong, isTrue);
      expect(p.inStartMs, 32000);
    });

    test('smooth style ignores phrases', () {
      final p = planTransition(
        a(phrases: outPhrases),
        a(),
        style: MixStyle.smooth,
      )!;
      expect(p.midSong, isFalse);
    });

    test('key-compatible pairs score higher', () {
      final out = a(key: 0, keyConf: 0.8);
      final good = transitionScore(out, a(key: 7, keyConf: 0.8))!;
      final bad = transitionScore(out, a(key: 1, keyConf: 0.8))!;
      final unsure = transitionScore(out, a(key: 7, keyConf: 0.2))!;
      expect(good - bad, closeTo(2.0, 1e-9));
      expect(unsure, closeTo(bad, 1e-9));
    });

    test('never exits before 60 s of play', () {
      final out = a(
        dur: 100000,
        outro: 90000,
        phrases: ph([.9, .3, .3, .3, .3, .3]),
      );
      final inn = a(phrases: ph([.3, .3, .9]));
      final p = planTransition(out, inn, style: MixStyle.dj)!;
      expect(p.outStartMs, greaterThanOrEqualTo(60000));
    });

    test('weak pair (no tempo match) falls back to smooth', () {
      final out = a(phrases: outPhrases);
      final p = planTransition(
        out,
        a(bpm: 140, phrases: ph([.3, .9])),
        style: MixStyle.dj,
      )!;
      expect(p.midSong, isFalse);
    });
  });
}
