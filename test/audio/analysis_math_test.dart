import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/audio/analysis_math.dart';
import 'package:tg_music/audio/track_analysis.dart';

const hop = 512 * 1000 / 11025; // ~46.44 ms

/// Click-train onset envelope: a decaying bump on every beat.
List<double> clicks(
  double bpm,
  double seconds, {
  double offsetMs = 0,
  int seed = 1,
  double noise = 0.0,
}) {
  final n = (seconds * 1000 / hop).round();
  final rnd = math.Random(seed);
  final period = 60000 / bpm;
  final out = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final t = i * hop - offsetMs;
    var v = 0.0;
    if (t >= -hop) {
      final d = t - (t / period).round() * period;
      v = math.exp(-(d * d) / (2 * 15 * 15));
    }
    out[i] = v + noise * rnd.nextDouble();
  }
  return out;
}

void main() {
  keyTests();
  test('120 BPM click train', () {
    final r = estimateTempo(clicks(120, 60), hop);
    expect(r.bpm, closeTo(120, 1.5));
    expect(r.beatMs, closeTo(500, 7));
    expect(r.confidence, greaterThan(0.5));
  });

  test('90 BPM click train', () {
    final r = estimateTempo(clicks(90, 60), hop);
    expect(r.bpm, closeTo(90, 1.5));
  });

  test('128 BPM click train', () {
    final r = estimateTempo(clicks(128, 90), hop);
    expect(r.bpm, closeTo(128, 2));
  });

  test('200 BPM folds to 100', () {
    final r = estimateTempo(clicks(200, 60), hop);
    expect(r.bpm, closeTo(100, 2));
  });

  test('beat phase is found', () {
    final r = estimateTempo(clicks(120, 60, offsetMs: 180), hop);
    expect(r.bpm, closeTo(120, 1.5));
    final d = (r.firstBeatMs - 180).abs();
    expect(math.min(d, (500 - d).abs()), lessThan(30));
  });

  test('noise has low confidence, click train is higher', () {
    final noisy = estimateTempo(
      clicks(120, 60, noise: 5, seed: 3).map((v) => v).toList(),
      hop,
    );
    final rnd = math.Random(7);
    final pure = estimateTempo([
      for (var i = 0; i < 1300; i++) rnd.nextDouble(),
    ], hop);
    expect(pure.confidence, lessThan(0.35));
    expect(
      noisy.confidence,
      lessThan(estimateTempo(clicks(120, 60), hop).confidence),
    );
  });

  test('silence and tiny input give no tempo', () {
    expect(estimateTempo(List.filled(1000, 0), hop).bpm, 0);
    expect(estimateTempo([1, 2, 3], hop).bpm, 0);
  });

  test('downbeat is the accented beat of the bar', () {
    // Beats 1, 5, 9, ... are three times louder in the low band.
    const period = 500.0;
    final low = clicks(120, 60);
    for (var i = 0; i < low.length; i++) {
      final beat = (i * hop / period).round();
      if (beat % 4 == 1) low[i] *= 3;
    }
    final r = estimateTempo(clicks(120, 60), hop, lowOnset: low);
    expect(r.downbeatMs, isNotNull);
    const bar = 4 * period;
    final d = (r.downbeatMs! - period) % bar;
    expect(math.min(d, bar - d), lessThan(30));
  });

  test('frame centre shifts the beat times and nothing else', () {
    final onset = clicks(120, 60, offsetMs: 180);
    final a = estimateTempo(onset, hop);
    final b = estimateTempo(onset, hop, frameCentreMs: 23.2);
    expect(b.firstBeatMs - a.firstBeatMs, closeTo(23.2, 1e-9));
    expect(b.bpm, a.bpm);
  });

  test('no low-band envelope means no downbeat', () {
    expect(estimateTempo(clicks(120, 60), hop).downbeatMs, isNull);
  });

  List<double> rmsOf(List<(double, double, double)> segs) {
    // (fromSec, toSec, level)
    final total = segs.last.$2;
    final n = (total * 1000 / hop).round();
    return [
      for (var i = 0; i < n; i++)
        () {
          final t = i * hop / 1000;
          for (final s in segs) {
            if (t >= s.$1 && t < s.$2) return s.$3;
          }
          return 0.0;
        }(),
    ];
  }

  test('quiet intro and outro are detected', () {
    // 0-1 s digital silence, 1-21 s quiet, 21-181 s loud, 181-201 quiet, 201-203 silence
    final rms = rmsOf([
      (0, 1, 0.0),
      (1, 21, 0.02),
      (21, 181, 0.2),
      (181, 201, 0.02),
      (201, 203, 0.0),
    ]);
    final s = analyzeStructure(rms, hop);
    expect(s.startMs, closeTo(1000, 60));
    expect(s.endMs, closeTo(201000, 60));
    // Smoothing (4 s centred) moves the crossing about 2 s early.
    expect(s.introEndMs, inInclusiveRange(17000, 24000));
    expect(s.outroStartMs, inInclusiveRange(178000, 185000));
    expect(s.loudnessDb, closeTo(-14, 0.5)); // 20*log10(0.2)
  });

  test('loud from the first frame has no intro', () {
    final rms = rmsOf([(0, 120, 0.2)]);
    final s = analyzeStructure(rms, hop);
    expect(s.startMs, 0);
    expect(s.introEndMs, lessThan(100));
    expect(s.outroStartMs, closeTo(s.endMs, 3000));
  });

  test('intro and outro are clamped to 40% / 45%', () {
    final rms = rmsOf([
      (0, 60, 0.01),
      (60, 70, 0.2),
      (70, 130, 0.01),
      (130, 140, 0.2),
    ]);
    final s = analyzeStructure(rms, hop);
    expect(s.introEndMs, lessThanOrEqualTo((s.endMs * 0.4).round() + 1));
    expect(
      s.outroStartMs,
      greaterThanOrEqualTo(s.endMs - (s.endMs * 0.45).round() - 1),
    );
  });

  test('all-silent audio', () {
    final s = analyzeStructure(List.filled(500, 0.0), hop);
    expect(s.startMs, 0);
    expect(s.introEndMs, 0);
    expect(s.outroStartMs, s.endMs);
  });

  test('truncated analysis ends at the real duration', () {
    final rms = rmsOf([(0, 100, 0.2)]);
    final s = analyzeStructure(
      rms,
      hop,
      totalDurationMs: 900000,
      truncated: true,
    );
    expect(s.endMs, 900000);
    expect(s.outroStartMs, 900000);
  });
}

List<double> _chromaFor(List<double> profile, int tonic) => [
  for (var i = 0; i < 12; i++) profile[(i - tonic) % 12],
];

void keyTests() {
  group('key', () {
    test('C major vs A minor', () {
      final c = detectKey(_chromaFor(kKrumhanslMajor, 0));
      expect(c.index, 0);
      expect(c.confidence, greaterThan(0.4));
      final a = detectKey(_chromaFor(kKrumhanslMinor, 9));
      expect(a.index, 12 + 9);
      // Triads: C E G vs A C E.
      final cTriad = List<double>.filled(12, 0.05)
        ..[0] = 1
        ..[4] = 0.8
        ..[7] = 0.9;
      expect(detectKey(cTriad).index, 0);
      final aTriad = List<double>.filled(12, 0.05)
        ..[9] = 1
        ..[0] = 0.8
        ..[4] = 0.9;
      expect(detectKey(aTriad).index, 21);
    });
    test('flat or empty chroma is unknown / unsure', () {
      expect(detectKey(List.filled(12, 0)).index, -1);
      expect(detectKey(List.filled(12, 1.0)).confidence, 0);
      expect(detectKey(const []).index, -1);
    });
    test('camelot codes', () {
      TrackAnalysis a(int k) => TrackAnalysis(
        bpm: 1,
        bpmConfidence: 1,
        beatMs: 1,
        firstBeatMs: 0,
        startMs: 0,
        endMs: 1,
        introEndMs: 0,
        outroStartMs: 1,
        loudnessDb: -10,
        durationMs: 1,
        keyIndex: k,
      );
      expect(a(0).camelot, '8B');
      expect(a(21).camelot, '8A');
      expect(a(7).camelot, '9B');
      expect(a(-1).camelot, isNull);
    });
  });

  group('phrases', () {
    test('8-bar grid at 120 BPM and energy normalised', () {
      const tempo = TempoResult(
        bpm: 120,
        confidence: 0.9,
        beatMs: 500,
        firstBeatMs: 100,
      );
      // 0-16 s quiet, then loud to 100 s.
      final n = (100000 / hop).round();
      final rms = [for (var i = 0; i < n; i++) i * hop < 16000 ? 0.05 : 0.2];
      final st = analyzeStructure(rms, hop);
      final ph = detectPhrases(rms, hop, tempo, st);
      expect(ph.first.startMs, closeTo(100, 1));
      expect(ph[1].startMs - ph[0].startMs, 16000);
      expect(ph[0].energy, lessThan(0.7));
      expect(ph.last.energy, closeTo(1, 0.01));
      for (final p in ph) {
        expect(p.energy, inInclusiveRange(0, 1));
      }
    });
    test('low confidence falls back to 16 s chunks', () {
      const tempo = TempoResult(
        bpm: 100,
        confidence: 0.1,
        beatMs: 600,
        firstBeatMs: 0,
      );
      final rms = List<double>.filled((70000 / hop).round(), 0.2);
      final st = analyzeStructure(rms, hop);
      final ph = detectPhrases(rms, hop, tempo, st);
      expect(ph.map((p) => p.startMs).take(3), [0, 16000, 32000]);
    });
    test('phrases start on the downbeat, not on the first beat', () {
      const tempo = TempoResult(
        bpm: 120,
        confidence: 0.9,
        beatMs: 500,
        firstBeatMs: 100,
        downbeatMs: 1500,
      );
      final n = (100000 / hop).round();
      final rms = List<double>.filled(n, 0.2);
      final st = analyzeStructure(rms, hop);
      final ph = detectPhrases(rms, hop, tempo, st);
      expect(ph[1].startMs, 1500);
      expect(ph[2].startMs - ph[1].startMs, 16000);
    });
  });

  group('track analysis model', () {
    Map<String, Object?> base() => {
      'bpm': 120,
      'bpmConfidence': 0.8,
      'beatMs': 500,
      'firstBeatMs': 120,
      'startMs': 100,
      'endMs': 179000,
      'introEndMs': 8000,
      'outroStartMs': 165000,
      'loudnessDb': -14.5,
      'durationMs': 180000,
    };

    test('downbeatMs round-trips and the version is 3', () {
      expect(TrackAnalysis.currentVersion, 3);
      final a = TrackAnalysis.fromJson({...base(), 'downbeatMs': 620.5});
      expect(a!.downbeatMs, 620.5);
      final back = TrackAnalysis.decode(a.encode());
      expect(back!.downbeatMs, 620.5);
      expect(back, a);
    });

    test('JSON cached before version 3 loads with no downbeat', () {
      final a = TrackAnalysis.fromJson({...base(), 'version': 2});
      expect(a, isNotNull);
      expect(a!.downbeatMs, isNull);
      expect(a.isCurrent, isFalse);
    });
  });
}
