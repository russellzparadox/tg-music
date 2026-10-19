import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/audio/track_analysis.dart';
import 'package:tg_music/ui/widgets/player/beat_clock.dart';

/// 120 BPM song (beat every 500 ms, first beat at 1000 ms), audible from
/// 0 to 60 s, first phrase at energy 0.5 and the second at 1.0 from 8 s.
TrackAnalysis _analysis({
  double firstEnergy = 0.5,
  double secondEnergy = 1.0,
  int startMs = 0,
  int endMs = 60000,
}) => TrackAnalysis(
  bpm: 120,
  bpmConfidence: 1,
  beatMs: 500,
  firstBeatMs: 1000,
  startMs: startMs,
  endMs: endMs,
  introEndMs: 4000,
  outroStartMs: 50000,
  loudnessDb: -10,
  durationMs: 60000,
  phrases: [AnalysisPhrase(0, firstEnergy), AnalysisPhrase(8000, secondEnergy)],
);

void main() {
  group('beatPulse', () {
    test('peaks at each beat, at the phrase energy', () {
      final a = _analysis(firstEnergy: 1.0);
      for (var k = 0; k < 10; k++) {
        final t = 1000 + k * 500;
        expect(beatPulse(t, a), closeTo(1.0, 1e-9), reason: 'beat $k');
      }
    });

    test('rises fast before a beat and decays after it', () {
      final a = _analysis(firstEnergy: 1.0);
      const beat = 4000; // 1000 + 6 * 500
      final atBeat = beatPulse(beat, a);
      expect(beatPulse(beat - 10, a), lessThan(atBeat));
      expect(beatPulse(beat - 10, a), greaterThan(0));

      final decay = [
        for (final d in [0, 50, 100, 150]) beatPulse(beat + d, a),
      ];
      for (var i = 1; i < decay.length; i++) {
        expect(decay[i], lessThan(decay[i - 1]));
      }
    });

    test('decays to zero within about 40% of the beat', () {
      final a = _analysis(firstEnergy: 1.0);
      const beat = 4000;
      // 40 % of 500 ms is 200 ms: silent from there until the next beat's
      // pre-beat rise.
      expect(beatPulse(beat + 200, a), 0);
      expect(beatPulse(beat + 250, a), 0);
      expect(beatPulse(beat + 150, a), greaterThan(0));
    });

    test('is 0 before startMs and after endMs', () {
      final a = _analysis(firstEnergy: 1.0, startMs: 2000, endMs: 30000);
      // 1500 ms is a beat, but before startMs.
      expect(beatPulse(1500, a), 0);
      expect(beatPulse(2500, a), greaterThan(0)); // a beat after startMs
      // 30500 ms is a beat, but after endMs.
      expect(beatPulse(30500, a), 0);
      expect(beatPulse(29500, a), greaterThan(0)); // a beat before endMs
    });

    test('scales with the phrase energy', () {
      final loud = _analysis(firstEnergy: 1.0);
      final quiet = _analysis(firstEnergy: 0.5);
      const beat = 4000;
      expect(
        beatPulse(beat, quiet),
        closeTo(beatPulse(beat, loud) * 0.5, 1e-9),
      );
      // The second phrase (energy 1.0 from 8 s) peaks at full strength.
      expect(beatPulse(9000, _analysis()), closeTo(1.0, 1e-9));
    });

    test('breathes gently at 0.5 Hz with no analysis', () {
      final values = [for (var t = 0; t <= 2000; t += 50) beatPulse(t, null)];
      expect(values.every((v) => v >= 0 && v <= breathPeak + 1e-9), isTrue);
      expect(values.reduce((a, b) => a > b ? a : b), greaterThan(0.1));
      // Period 2 s: the value repeats after one period.
      expect(beatPulse(300, null), closeTo(beatPulse(2300, null), 1e-9));
    });

    test('extrapolation stops after the cap', () {
      expect(extrapolatePositionMs(1000, 50), 1050);
      expect(extrapolatePositionMs(1000, 5000), 1000 + 400);
      expect(extrapolatePositionMs(1000, -20), 1000);
    });
  });

  group('BeatClock', () {
    Widget host({
      required bool playing,
      required TrackAnalysis? analysis,
      bool active = true,
      bool reduce = false,
    }) => MaterialApp(
      home: BeatClock(
        positionMs: 4000,
        playing: playing,
        analysis: analysis,
        active: active,
        reduceMotion: reduce,
        child: Builder(
          builder: (context) {
            final listenable = BeatClock.of(context);
            return ValueListenableBuilder<BeatFrame>(
              valueListenable: listenable,
              builder: (context, f, _) =>
                  Text('pulse ${f.pulse.toStringAsFixed(3)}'),
            );
          },
        ),
      ),
    );

    testWidgets('schedules no frames while paused', (tester) async {
      await tester.pumpWidget(host(playing: false, analysis: _analysis()));
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      // Still idle a few frames later.
      await tester.pump(const Duration(milliseconds: 500));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ticks while playing and stops when paused', (tester) async {
      await tester.pumpWidget(host(playing: true, analysis: _analysis()));
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(host(playing: false, analysis: _analysis()));
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no ticking when the effect is inactive or reduced', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(playing: true, analysis: _analysis(), active: false),
      );
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      await tester.pumpWidget(
        host(playing: true, analysis: _analysis(), reduce: true),
      );
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('isActive reflects the active flag', (tester) async {
      late bool seen;
      await tester.pumpWidget(
        MaterialApp(
          home: BeatClock(
            positionMs: 0,
            playing: false,
            analysis: null,
            active: false,
            child: Builder(
              builder: (context) {
                seen = BeatClock.isActive(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(seen, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
