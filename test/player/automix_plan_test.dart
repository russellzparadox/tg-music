import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/automix.dart';
import 'package:tg_music/player/mix_fx.dart';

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
      expect(p.mixMs, 12000); // 24 beats of 500 ms, capped at 12 s
      expect(p.speed, closeTo(120 / 124, 1e-9));
      expect(p.rampBackMs, 16000 * 1); // 8 bars of the incoming grid
      // The outro starts at 208 s; the exit is pulled to a bar at most 15 s
      // before the blend would end at the song's end (213 s, rounded up).
      expect(p.outStartMs, 214000);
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
      expect(p.outStartMs, 240000 - 12000);
      expect(p.outStartMs % 500, 0);
    });

    test('long soft outro: the exit is at most 15 s before the blend ends', () {
      // The outro starts 140 s before the end of a 240 s song.
      final p = planTransition(a(outro: 100000), a())!;
      expect(p.outStartMs, greaterThanOrEqualTo(240000 - p.mixMs - 15000));
      expect(p.outStartMs, lessThanOrEqualTo(240000 - p.mixMs));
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

    test('mix is clamped to 6-12 s and 25 % of the shorter song', () {
      expect(
        planTransition(a(bpm: 200, beat: 300), a(bpm: 200, beat: 300))!.mixMs,
        7200, // 24 beats of 300 ms
      );
      expect(
        planTransition(a(bpm: 60, beat: 1000), a(bpm: 60, beat: 1000))!.mixMs,
        12000, // 24 beats would be 24 s: capped
      );
      final short = planTransition(a(dur: 40000, outro: 30000), a())!;
      expect(short.mixMs, 10000);
      expect(planTransition(a(dur: 4000, outro: 3000), a()), isNull);
    });

    test('speed deviation stays within 6 % and eases over >= 8 bars', () {
      for (final bpm in [114.0, 120.0, 127.0]) {
        final p = planTransition(a(bpm: 120), a(bpm: bpm))!;
        expect((p.speed - 1).abs(), lessThanOrEqualTo(0.06));
        if (p.speed != 1.0) {
          expect(p.rampBackMs, greaterThanOrEqualTo(8 * 4 * 500 - 1));
          // at most ~0.4 % speed change per second on average
          expect(
            (p.speed - 1).abs() / (p.rampBackMs / 1000),
            lessThanOrEqualTo(0.0041),
          );
        }
      }
      expect(planTransition(a(bpm: 120), a(bpm: 100)), isNotNull);
      expect(planTransition(a(bpm: 120), a(bpm: 100))!.tempoMatched, isFalse);
    });

    test(
      'beat phase: exit on the outgoing bar grid, entry on the beat grid',
      () {
        MixAnalysis g(num bpm, num beat, num first, {num intro = 8000}) =>
            MixAnalysis(
              bpm: bpm,
              bpmConfidence: 0.9,
              beatMs: beat,
              firstBeatMs: first,
              startMs: 700,
              endMs: 240000,
              introEndMs: intro,
              outroStartMs: 205000,
              loudnessDb: -14,
              durationMs: 240000,
            );
        // 123 BPM-ish grids with odd phases, plus half and double tempo.
        for (final (ob, ib) in [
          (487.8, 487.8),
          (487.8, 975.6),
          (487.8, 243.9),
        ]) {
          final out = g(60000 / ob, ob, 313);
          final inn = g(60000 / ib, ib, 421, intro: 40000);
          final p = planTransition(out, inn)!;
          expect(p.tempoMatched, isTrue, reason: '$ob/$ib');
          final bars = (p.outStartMs - 313) / (4 * ob);
          expect((bars - bars.round()).abs() * 4 * ob, lessThan(1.0));
          final beats = (p.inStartMs - 421) / ib;
          expect((beats - beats.round()).abs() * ib, lessThan(1.0));
        }
      },
    );

    test('loudness trim is within +-6 dB', () {
      expect(planTransition(a(loud: -8), a(loud: -20))!.trimDb, 6);
      expect(planTransition(a(loud: -20), a(loud: -8))!.trimDb, -6);
    });
  });

  group('curves', () {
    test('curves are exactly equal-power and start/end smoothly', () {
      expect(mixOutVolume(0), 1);
      expect(mixOutVolume(1), 0);
      expect(mixInVolume(0), 0);
      expect(mixInVolume(1), 1);
      for (var i = 0; i <= 100; i++) {
        final t = i / 100;
        final o = mixOutVolume(t), n = mixInVolume(t);
        expect(o * o + n * n, closeTo(1, 1e-9), reason: 't=$t');
      }
      // Zero slope at both ends: no click when a voice starts or stops.
      expect(1 - mixOutVolume(0.01), lessThan(1e-3));
      expect(mixInVolume(0.01), lessThan(0.01));
      expect(mixOutVolume(0.99), lessThan(0.01));
    });

    test('outgoing holds, incoming takes over after the middle', () {
      expect(mixOutVolume(0.25), greaterThan(0.98)); // holds
      expect(mixOutVolume(0.5), greaterThan(mixInVolume(0.5)));
      expect(mixInVolume(0.75), greaterThan(mixOutVolume(0.75)));
      var lastO = 1.0, lastI = 0.0;
      for (var i = 1; i <= 200; i++) {
        final t = i / 200;
        // Monotonic, and no step bigger than 2 % per 20 Hz tick of a 6 s mix.
        expect(mixOutVolume(t), lessThanOrEqualTo(lastO));
        expect(mixInVolume(t), greaterThanOrEqualTo(lastI));
        expect(lastO - mixOutVolume(t), lessThan(0.02));
        expect(mixInVolume(t) - lastI, lessThan(0.02));
        lastO = mixOutVolume(t);
        lastI = mixInVolume(t);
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
      // Eased: tiny change right after the start, monotonic, no overshoot.
      expect((mixSpeedAfter(p, 100) - p.speed).abs(), lessThan(1e-3));
      var last = p.speed;
      for (var i = 1; i <= 100; i++) {
        final v = mixSpeedAfter(p, p.rampBackMs * i / 100);
        expect(v, greaterThanOrEqualTo(last - 1e-12)); // speed < 1 here
        expect(v, lessThanOrEqualTo(1.0));
        last = v;
      }
      expect(driftNudge(AutoMix.driftToleranceMs - 2), 1.0);
      expect(driftNudge(30), lessThan(1.0)); // past the 12 ms dead zone
      expect(driftNudge(100), lessThan(1.0));
      expect(driftNudge(-100), greaterThan(1.0));
      expect(driftNudge(100000), closeTo(1 - AutoMix.maxNudge, 1e-9));
      // Continuous at the edge of the dead zone: no bang-bang.
      expect(
        (driftNudge(AutoMix.driftToleranceMs + 1) - 1).abs(),
        lessThan(0.001),
      );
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

    void expectMidToMid(TransitionPlan p, MixAnalysis out, MixAnalysis inn) {
      expect(p.midSong, isTrue);
      expect(p.outStartMs, greaterThanOrEqualTo(60000));
      expect(p.outStartMs / 240000, inInclusiveRange(0.40, 0.75));
      expect(p.inStartMs, lessThanOrEqualTo(0.70 * 240000)); // never last 25 %
      expect(p.outStartMs + p.mixMs, lessThanOrEqualTo(240000));
    }

    test('exits at the end of a loud phrase before a drop, mid-song', () {
      final out = a(phrases: outPhrases);
      final inn = a(phrases: ph([.3, .3, .9, .9]));
      final p = planTransition(out, inn, style: MixStyle.dj)!;
      expectMidToMid(p, out, inn);
      expect(p.outStartMs, 128000); // 53 % of the song
      expect(p.type, TransitionType.bassSwap);
    });

    test(
      'bass swap enters the build so the strongest phrase lands on the swap',
      () {
        final out = a(phrases: outPhrases);
        final inn = a(phrases: ph([.3, .3, .9, .3]));
        final p = planTransition(out, inn, style: MixStyle.dj)!;
        final tl = buildMixTimeline(p);
        final swap =
            tl.batches
                .firstWhere(
                  (b) => b.side == MixSide.inn && b.atMs > p.outStartMs,
                )
                .atMs -
            p.outStartMs;
        expect(
          p.inStartMs,
          lessThanOrEqualTo(32000),
        ); // at/before the strong one
        expect(
          p.inStartMs,
          greaterThanOrEqualTo(16000),
        ); // not before the build
        expect(p.inStartMs + swap * p.speed, closeTo(32000, 2000));
      },
    );

    test('incompatible tempo: filter + echo, enters on the strong phrase', () {
      final out = a(phrases: outPhrases);
      final inn = a(bpm: 140, phrases: ph([.3, .3, .9, .3]));
      final p = planTransition(out, inn, style: MixStyle.dj)!;
      expectMidToMid(p, out, inn);
      expect(p.type, TransitionType.filterEcho);
      expect(p.inStartMs, 32000);
      expect(p.speed, 1.0);
      expect(p.tempoMatched, isFalse);
      expect(p.preRollMs, 4000); // two bars of 2 s
    });

    test(
      'low confidence or no phrases: 16 s chunks, filter + echo, mid-song',
      () {
        final inn = a(conf: 0.2);
        final out = a(conf: 0.2);
        final p = planTransition(out, inn, style: MixStyle.dj)!;
        expectMidToMid(p, out, inn);
        expect(p.type, TransitionType.filterEcho);
        expect(p.outStartMs % 16000, 0);
        expect(p.inStartMs % 16000, 0);
        // One side unsure is enough.
        final q = planTransition(
          a(phrases: outPhrases),
          a(conf: 0.2),
          style: MixStyle.dj,
        )!;
        expect(q.type, TransitionType.filterEcho);
        expect(q.midSong, isTrue);
      },
    );

    test(
      'quick cut: only for high energy, a very good pair and when allowed',
      () {
        final hot = ph(List.filled(15, 0.95));
        final out = a(phrases: hot, key: 0, keyConf: 0.9);
        final inn = a(phrases: ph(List.filled(4, 0.95)), key: 0, keyConf: 0.9);
        expect(
          planTransition(out, inn, style: MixStyle.dj)!.type,
          TransitionType.bassSwap,
        );
        final cut = planTransition(
          out,
          inn,
          style: MixStyle.dj,
          allowQuickCut: true,
        )!;
        expect(cut.type, TransitionType.quickCut);
        expect(cut.mixMs, 4000); // two bars
        expectMidToMid(cut, out, inn);
        // Medium energy never cuts.
        final calm = planTransition(
          a(phrases: ph(List.filled(15, 0.6)), key: 0, keyConf: 0.9),
          a(phrases: ph(List.filled(4, 0.6)), key: 0, keyConf: 0.9),
          style: MixStyle.dj,
          allowQuickCut: true,
        )!;
        expect(calm.type, TransitionType.bassSwap);
      },
    );

    test('a high score blends over 6 bars, otherwise 4', () {
      final good = planTransition(
        a(phrases: outPhrases, key: 0, keyConf: 0.9),
        a(phrases: ph([.3, .3, .9, .9]), key: 0, keyConf: 0.9),
        style: MixStyle.dj,
      )!;
      expect(good.bars, closeTo(6, 1e-9)); // (4 layered + 2) bars
      final plain = planTransition(
        a(phrases: outPhrases),
        a(phrases: ph([.3, .3, .9, .9])),
        style: MixStyle.dj,
      )!;
      expect(plain.bars, closeTo(4, 1e-9)); // (2 layered + 2) bars
      expect(plain.mixMs, greaterThanOrEqualTo(6000));
    });

    test('DJ lengths: bass swap (layer + 2) bars, cut and echo 2 bars', () {
      final out = a(phrases: outPhrases);
      // A plain pair: 2 layered bars, so the swap falls after bar 2 of 4.
      final plain = planTransition(
        out,
        a(phrases: ph([.3, .3, .9, .9])),
        style: MixStyle.dj,
      )!;
      expect(plain.type, TransitionType.bassSwap);
      final bar = plain.outBeatMs * 4;
      expect(plain.mixMs, 4 * bar);
      // A high score: 4 layered bars, 6 in all.
      final good = planTransition(
        a(phrases: outPhrases, key: 0, keyConf: 0.9),
        a(phrases: ph([.3, .3, .9, .9]), key: 0, keyConf: 0.9),
        style: MixStyle.dj,
      )!;
      expect(good.mixMs, 6 * bar);
      int offsetOf(
        MixTimeline t,
        TransitionPlan p,
        MixSide side,
        bool Function(FxStep) hit,
      ) =>
          t.batches.firstWhere((b) => b.side == side && b.steps.any(hit)).atMs -
          p.outStartMs;
      final t = buildMixTimeline(plain);
      expect(
        offsetOf(t, plain, MixSide.out, (s) => s.param == FxParam.bassDb),
        2 * bar,
      );
      expect(
        offsetOf(
          t,
          plain,
          MixSide.out,
          (s) => s.param == FxParam.gain && s.target == 0,
        ),
        3 * bar, // the outgoing fader is cut one bar after the swap
      );
      expect(t.sounds.single.atMs - plain.outStartMs, bar); // swell before it
      final tg = buildMixTimeline(good);
      expect(
        offsetOf(tg, good, MixSide.out, (s) => s.param == FxParam.bassDb),
        4 * bar,
      );
      expect(
        offsetOf(
          tg,
          good,
          MixSide.out,
          (s) => s.param == FxParam.gain && s.target == 0,
        ),
        5 * bar,
      );
      // Filter + echo (no beat match): two bars.
      final echo = planTransition(
        out,
        a(bpm: 140, phrases: ph([.3, .3, .9, .3])),
        style: MixStyle.dj,
      )!;
      expect(echo.type, TransitionType.filterEcho);
      expect(echo.mixMs, 2 * echo.outBeatMs * 4);
    });

    test('smooth mode keeps the outro: bass swap or filter + echo', () {
      final s1 = planTransition(a(), a())!;
      expect(s1.type, TransitionType.bassSwap);
      expect(s1.midSong, isFalse);
      final s2 = planTransition(a(), a(bpm: 140))!;
      expect(s2.type, TransitionType.filterEcho);
      expect(s2.midSong, isFalse);
      // The 208 s outro is pulled to 15 s before the 8 s blend would end.
      expect(s2.outStartMs, 218000);
    });

    test('a song too short for a mid-song exit falls back to smooth', () {
      // 40-75 % of 70 s is 28-52 s, before the 60 s minimum listening time.
      final p = planTransition(
        a(dur: 70000, outro: 55000),
        a(),
        style: MixStyle.dj,
      )!;
      expect(p.midSong, isFalse);
    });

    test('plan describes itself for the diagnostics log', () {
      final out = a(phrases: outPhrases, key: 0, keyConf: 0.8);
      final inn = a(phrases: ph([.3, .3, .9, .9]), key: 7, keyConf: 0.8);
      final p = planTransition(out, inn, style: MixStyle.dj)!;
      final line = p.describe(out, inn, style: MixStyle.dj);
      for (final part in [
        'style=dj',
        'exit=',
        'entry=',
        'bars',
        'bpm 120.0->120.0',
        'key 8B->9B',
        'score=',
      ]) {
        expect(line, contains(part));
      }
      expect(p.bars, closeTo(p.mixMs / 2000, 1e-9));
      expect(line, contains('type=bassSwap'));
      expect(line, contains('% of song'));
      expect(line, contains('fx: '));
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
  });

  group('timelines', () {
    FxStep? find(MixTimeline t, MixSide side, FxParam p, {int last = 0}) {
      final all = [
        for (final b in t.forSide(side)) ...b.steps.where((e) => e.param == p),
      ];
      return all.isEmpty ? null : (last == 1 ? all.last : all.first);
    }

    int at(
      MixTimeline t,
      MixSide side,
      FxParam p,
      TransitionPlan plan, {
      bool lastOne = false,
    }) {
      final hits = [
        for (final b in t.forSide(side))
          if (b.steps.any((e) => e.param == p)) b.atMs - plan.outStartMs,
      ];
      return lastOne ? hits.last : hits.first;
    }

    test('bass swap: on a bar line at the middle of the overlap', () {
      final p = planTransition(a(), a())!; // 24 beats: 12 s, 2 s per bar
      expect(p.type, TransitionType.bassSwap);
      final t = buildMixTimeline(p);
      // Incoming opens quiet, without bass, high-passed.
      expect(t.inInitial.map((e) => (e.param, e.target)), [
        (FxParam.gain, 0.0),
        (FxParam.bassDb, -40.0),
        (FxParam.lowCutHz, 120.0),
      ]);
      expect(find(t, MixSide.inn, FxParam.gain)!.rampMs, 6000); // 3 bars
      final swap = at(t, MixSide.out, FxParam.bassDb, p);
      expect(swap, 6000);
      expect(swap % 2000, 0);
      expect(find(t, MixSide.out, FxParam.bassDb)!.target, -40);
      expect(at(t, MixSide.inn, FxParam.bassDb, p), swap);
      expect(find(t, MixSide.inn, FxParam.bassDb)!.target, 0);
      expect(find(t, MixSide.inn, FxParam.lowCutHz)!.target, 20);
      // Last 3 bars: outgoing high-pass up (exp) while its gain goes to 0.
      final cut = find(t, MixSide.out, FxParam.lowCutHz)!;
      expect(cut.target, 1200);
      expect(cut.shape, FxShape.exp);
      expect(cut.rampMs, 6000);
      final g = find(t, MixSide.out, FxParam.gain)!;
      expect(g.target, 0);
      expect(g.shape, FxShape.sCurve);
      expect(at(t, MixSide.out, FxParam.gain, p) + g.rampMs, p.mixMs);
    });

    test('bass swap lands on a bar line for odd bar counts', () {
      final p = planTransition(
        a(bpm: 60, beat: 1000),
        a(bpm: 60, beat: 1000),
      )!; // 20 s clamp = 5 bars of 4 s
      final t = buildMixTimeline(p);
      final swap = at(t, MixSide.out, FxParam.bassDb, p);
      expect(swap % 4000, 0);
      expect((swap - p.mixMs / 2).abs(), lessThanOrEqualTo(2000));
    });

    test(
      'state during the swap: bass leaves one song and enters the other',
      () {
        final p = planTransition(a(), a())!;
        final t = buildMixTimeline(p);
        final swapAt = p.outStartMs + 6000;
        expect(t.stateAt(MixSide.inn, p.outStartMs)[FxParam.bassDb], -40);
        expect(t.stateAt(MixSide.inn, swapAt - 10)[FxParam.bassDb], -40);
        expect(t.stateAt(MixSide.inn, swapAt + 200)[FxParam.bassDb], 0);
        expect(t.stateAt(MixSide.out, swapAt - 10)[FxParam.bassDb], 0);
        expect(t.stateAt(MixSide.out, swapAt + 200)[FxParam.bassDb], -40);
        // The incoming gain rises over 3 bars and the outgoing falls to 0.
        expect(t.stateAt(MixSide.inn, p.outStartMs)[FxParam.gain], 0);
        expect(
          t.stateAt(MixSide.inn, p.outStartMs + 3000)[FxParam.gain],
          closeTo(0.5, 1e-9),
        );
        expect(t.stateAt(MixSide.inn, p.outStartMs + p.mixMs)[FxParam.gain], 1);
        expect(t.stateAt(MixSide.out, p.outStartMs + p.mixMs)[FxParam.gain], 0);
        // Neutral elsewhere; lowCut of the outgoing song swept up by the end.
        expect(
          t.stateAt(MixSide.out, p.outStartMs + p.mixMs)[FxParam.lowCutHz],
          closeTo(1200, 1e-6),
        );
        expect(
          t.stateAt(MixSide.inn, p.outStartMs + p.mixMs)[FxParam.lowCutHz],
          20,
        );
      },
    );

    test('filter + echo: echo uses the beat length, filters sweep up', () {
      final p = planTransition(a(beat: 480), a(bpm: 140))!;
      expect(p.type, TransitionType.filterEcho);
      final t = buildMixTimeline(p);
      final first = t.batches.first;
      expect(first.side, MixSide.out);
      expect(first.atMs, p.outStartMs - 2 * 4 * 480); // two bars before
      expect(first.steps.first.param, FxParam.echoMs); // before echoWet
      expect(first.steps.first.target, 480);
      final low = find(t, MixSide.out, FxParam.lowCutHz)!;
      expect((low.target, low.shape, low.rampMs), (800.0, FxShape.exp, 3840));
      final wet = find(t, MixSide.out, FxParam.echoWet)!;
      expect(wet.target, 0.45);
      // Outgoing gain fades over the next two bars; incoming opens up.
      expect(at(t, MixSide.out, FxParam.gain, p), 0);
      final og = find(t, MixSide.out, FxParam.gain)!;
      expect((og.target, og.rampMs), (0.0, 3840));
      expect(t.inInitial.map((e) => (e.param, e.target)), [
        (FxParam.highCutHz, 800.0),
        (FxParam.gain, 0.0),
      ]);
      final high = find(t, MixSide.inn, FxParam.highCutHz)!;
      expect((high.target, high.shape), (20000.0, FxShape.exp));
      final ig = find(t, MixSide.inn, FxParam.gain)!;
      expect((ig.target, ig.shape), (1.0, FxShape.eqIn));
      expect(t.stateAt(MixSide.inn, p.outStartMs)[FxParam.highCutHz], 800);
      expect(
        t.stateAt(MixSide.inn, p.outStartMs + 3840)[FxParam.highCutHz],
        20000,
      );
    });

    test(
      'quick cut: one bar, outgoing high-pass sweeps up, incoming lands',
      () {
        final hot = ph(List.filled(15, 0.95));
        final p = planTransition(
          a(phrases: hot, key: 0, keyConf: 0.9),
          a(phrases: ph(List.filled(4, 0.95)), key: 0, keyConf: 0.9),
          style: MixStyle.dj,
          allowQuickCut: true,
        )!;
        final t = buildMixTimeline(p);
        expect(p.mixMs, 4000); // two bars
        expect(t.inInitial.single.target, 0);
        expect(find(t, MixSide.inn, FxParam.gain)!.target, 1);
        expect(at(t, MixSide.inn, FxParam.gain, p), 0);
        final cut = find(t, MixSide.out, FxParam.lowCutHz)!;
        expect(cut.target, greaterThan(500));
        expect(cut.rampMs, 2000);
        expect(t.stateAt(MixSide.out, p.outStartMs + 2000)[FxParam.gain], 0);
      },
    );

    test(
      'DJ timelines: no volume fades, only cuts, EQ swaps, echo and sounds',
      () {
        final out = a(
          phrases: ph([for (var i = 0; i < 15; i++) i < 8 ? 0.9 : 0.3]),
        );
        final plans = [
          planTransition(
            out,
            a(phrases: ph([.3, .3, .9, .9])),
            style: MixStyle.dj,
          )!,
          planTransition(
            out,
            a(bpm: 140, phrases: ph([.3, .3, .9, .3])),
            style: MixStyle.dj,
          )!,
          planTransition(
            a(phrases: ph(List.filled(15, 0.95)), key: 0, keyConf: 0.9),
            a(phrases: ph(List.filled(4, 0.95)), key: 0, keyConf: 0.9),
            style: MixStyle.dj,
            allowQuickCut: true,
          )!,
        ];
        expect(plans.map((p) => p.type), [
          TransitionType.bassSwap,
          TransitionType.filterEcho,
          TransitionType.quickCut,
        ]);
        for (final p in plans) {
          final t = buildMixTimeline(p);
          final steps = [...t.inInitial, for (final b in t.batches) ...b.steps];
          for (final s in steps.where((s) => s.param == FxParam.gain)) {
            // A fade would be a long ramp; DJ gain moves take at most half a beat.
            expect(
              s.rampMs,
              lessThanOrEqualTo(p.outBeatMs / 2),
              reason: '${p.type.name}: $s',
            );
          }
          expect(t.sounds, isNotEmpty, reason: p.type.name);
        }
        expect(buildMixTimeline(plans[0]).sounds.map((s) => s.kind), [
          SfxKind.swell,
        ]);
        expect(buildMixTimeline(plans[1]).sounds.map((s) => s.kind), [
          SfxKind.riser,
          SfxKind.impact,
        ]);
        expect(buildMixTimeline(plans[2]).sounds.map((s) => s.kind), [
          SfxKind.riser,
          SfxKind.impact,
        ]);
      },
    );

    test('every batch lies inside the pre-roll and the overlap', () {
      for (final (o, i) in [
        (a(), a()),
        (a(), a(bpm: 140)),
        (a(conf: 0.2), a()),
      ]) {
        final p = planTransition(o, i, style: MixStyle.dj)!;
        final t = buildMixTimeline(p);
        for (final b in t.batches) {
          expect(b.atMs, greaterThanOrEqualTo(p.outStartMs - p.preRollMs));
          expect(b.atMs, lessThanOrEqualTo(p.outStartMs + p.mixMs));
        }
        final times = [for (final b in t.batches) b.atMs];
        expect(times, [...times]..sort());
        expect(t.summary(p.outStartMs), isNotEmpty);
      }
    });
  });

  test('every type starts the deck silent (the deck is prepared early)', () {
    final cases = <(MixAnalysis, MixAnalysis, MixStyle)>[
      (a(), a(bpm: 124), MixStyle.smooth), // bass swap
      (a(), a(bpm: 150, beat: 400), MixStyle.smooth), // filter + echo
      (a(), a(bpm: 140), MixStyle.dj), // DJ
    ];
    final seen = <TransitionType>{};
    for (final c in cases) {
      final p = planTransition(c.$1, c.$2, style: c.$3, allowQuickCut: true)!;
      seen.add(p.type);
      final t = buildMixTimeline(p);
      final gain = t.inInitial.where((e) => e.param == FxParam.gain);
      expect(gain, isNotEmpty, reason: p.type.name);
      for (final g in gain) {
        expect(g.target, 0, reason: p.type.name);
      }
    }
    expect(seen.length, greaterThanOrEqualTo(2));
  });

  group('smooth plan ends neutral at the hand-off', () {
    final cases = <String, (MixAnalysis, MixAnalysis)>{
      'matched tempo (bass swap)': (a(), a(bpm: 124)),
      'matched, slow': (a(bpm: 70, beat: 857), a(bpm: 72, beat: 833)),
      'unmatched (filter + echo)': (a(), a(bpm: 150, beat: 400)),
      'low confidence': (a(conf: 0.1), a(conf: 0.1)),
      'short songs': (a(dur: 40000, outro: 30000), a(dur: 40000)),
    };
    cases.forEach((name, pair) {
      test(name, () {
        final plan = planTransition(pair.$1, pair.$2, style: MixStyle.smooth);
        expect(plan, isNotNull);
        expect(plan!.dj, isFalse);
        final tl = buildMixTimeline(plan);
        final end = plan.outStartMs + plan.mixMs;
        // Nothing is still ramping when the main player takes over.
        for (final b in tl.batches) {
          for (final st in b.steps) {
            if (st.param == FxParam.echoMs) continue;
            expect(
              b.atMs + st.rampMs,
              lessThanOrEqualTo(end),
              reason: '${st.param.name} on ${b.side.name} ends after the mix',
            );
          }
        }
        // The deck the main player copies is plain: full level, no filters.
        final inn = tl.stateAt(MixSide.inn, end);
        for (final p in fxNeutral.keys) {
          expect(inn[p], closeTo(fxNeutral[p]!, 1e-6), reason: p.name);
        }
        // The outgoing song is silent.
        expect(tl.stateAt(MixSide.out, end)[FxParam.gain], closeTo(0, 1e-6));
        // ...and the state a tick (50 ms) later is the same: no late motion.
        final later = tl.stateAt(MixSide.inn, end + 50);
        for (final p in fxNeutral.keys) {
          expect(later[p], closeTo(inn[p]!, 1e-9), reason: p.name);
        }
      });
    });
  });
}
