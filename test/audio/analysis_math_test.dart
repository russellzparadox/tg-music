import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/audio/analysis_math.dart';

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
