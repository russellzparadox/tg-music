import 'dart:math' as math;

/// Pure-Dart reference of the AutoMix estimators. `TrackAnalyzer.kt` follows
/// this algorithm step for step; keep the two in sync (and bump
/// `TrackAnalysis.currentVersion` when the maths changes).
///
/// Inputs are per-frame series with one value per hop of [hopMs]:
///  - onset: spectral-flux onset strength (>= 0);
///  - rms: linear RMS energy of the frame's samples (0..1 full scale).

const double kMinBpm = 70;
const double kMaxBpm = 180;
const double kFoldLow = 80;
const double kFoldHigh = 160;
const double kSilenceDb = -45;
const double kSmoothMs = 4000;
const double kEnergyRatio = 0.7;
const double kMaxIntroFraction = 0.4;
const double kMaxOutroFraction = 0.45;

class TempoResult {
  const TempoResult({
    required this.bpm,
    required this.confidence,
    required this.beatMs,
    required this.firstBeatMs,
  });
  final double bpm;
  final double confidence;
  final double beatMs;
  final double firstBeatMs;
}

class StructureResult {
  const StructureResult({
    required this.startMs,
    required this.endMs,
    required this.introEndMs,
    required this.outroStartMs,
    required this.loudnessDb,
  });
  final int startMs;
  final int endMs;
  final int introEndMs;
  final int outroStartMs;
  final double loudnessDb;
}

class EnvelopeAnalysis {
  const EnvelopeAnalysis(this.tempo, this.structure);
  final TempoResult tempo;
  final StructureResult structure;
}

/// Runs both estimators. [totalDurationMs] is the real song length; when the
/// analysed audio was cut short (the 12 minute cap) pass [truncated] so the
/// end and the outro are set to the song's end instead of the cut.
EnvelopeAnalysis analyzeEnvelopes(
  List<double> onset,
  List<double> rms,
  double hopMs, {
  int? totalDurationMs,
  bool truncated = false,
}) => EnvelopeAnalysis(
  estimateTempo(onset, hopMs),
  analyzeStructure(
    rms,
    hopMs,
    totalDurationMs: totalDurationMs,
    truncated: truncated,
  ),
);

/// Linear-interpolated read of [a] at fractional index [x]; 0 outside.
double _at(List<double> a, double x) {
  if (x < 0 || x > a.length - 1) return 0;
  final i = x.floor();
  if (i >= a.length - 1) return a[a.length - 1];
  final f = x - i;
  return a[i] * (1 - f) + a[i + 1] * f;
}

/// Onset envelope minus its ~1 s moving average, half-wave rectified.
List<double> _detrend(List<double> onset, double hopMs) {
  final n = onset.length;
  final half = math.max(1, (500 / hopMs).round());
  final prefix = List<double>.filled(n + 1, 0);
  for (var i = 0; i < n; i++) {
    prefix[i + 1] = prefix[i] + onset[i];
  }
  final out = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final lo = math.max(0, i - half);
    final hi = math.min(n, i + half + 1);
    final mean = (prefix[hi] - prefix[lo]) / (hi - lo);
    final v = onset[i] - mean;
    out[i] = v > 0 ? v : 0;
  }
  return out;
}

/// BPM, confidence and beat phase from an onset envelope.
///
/// Autocorrelation over lags for 70..180 BPM in 0.5 BPM steps (fractional lags
/// by linear interpolation); each candidate scores acf(L) + acf(2L)/2 + acf(3L)/3 + acf(4L)/4
/// (the multiples average out the frame quantisation of the lag).
/// The best candidate is folded into 80..160. Confidence is how far the peak
/// stands above the mean score. The phase is the offset in [0, period) whose
/// comb of beats collects the most onset strength.
TempoResult estimateTempo(List<double> onset, double hopMs) {
  const none = TempoResult(bpm: 0, confidence: 0, beatMs: 0, firstBeatMs: 0);
  final n = onset.length;
  if (n < 16 || hopMs <= 0) return none;
  final env = _detrend(onset, hopMs);
  var energy = 0.0;
  for (final v in env) {
    energy += v;
  }
  if (energy <= 1e-9) return none;

  double acf(double lag) {
    if (lag >= n - 1) return 0;
    var s = 0.0;
    final end = n - 1 - lag;
    for (var i = 0; i < n; i++) {
      if (i > end) break;
      final v = env[i];
      if (v == 0) continue;
      s += v * _at(env, i + lag);
    }
    return s / (n - lag);
  }

  final scores = <double>[];
  final bpms = <double>[];
  var bestScore = -1.0;
  var bestBpm = 0.0;
  for (var bpm = kMinBpm; bpm <= kMaxBpm; bpm += 0.5) {
    final lag = 60000 / bpm / hopMs;
    final s =
        acf(lag) +
        0.5 * acf(lag * 2) +
        0.33 * acf(lag * 3) +
        0.25 * acf(lag * 4);
    scores.add(s);
    bpms.add(bpm);
    if (s > bestScore) {
      bestScore = s;
      bestBpm = bpm;
    }
  }
  if (bestScore <= 0) return none;
  var mean = 0.0;
  for (final s in scores) {
    mean += s;
  }
  mean /= scores.length;
  final ratio = mean > 0 ? bestScore / mean : 10.0;
  final confidence = ((ratio - 1) / 3).clamp(0.0, 1.0);

  // Parabolic refinement around the peak.
  var refined = bestBpm;
  final k = bpms.indexOf(bestBpm);
  if (k > 0 && k < scores.length - 1) {
    final a = scores[k - 1], b = scores[k], c = scores[k + 1];
    final d = a - 2 * b + c;
    if (d < 0) refined = bestBpm + 0.5 * 0.5 * (a - c) / d;
  }
  var bpm = refined;
  while (bpm < kFoldLow) {
    bpm *= 2;
  }
  while (bpm > kFoldHigh) {
    bpm /= 2;
  }

  final beatMs = 60000 / bpm;
  final period = beatMs / hopMs;
  // Phase: best-aligned comb offset (0.25 frame steps).
  var bestPhase = 0.0;
  var bestSum = -1.0;
  for (var ph = 0.0; ph < period; ph += 0.25) {
    var s = 0.0;
    for (var x = ph; x <= n - 1; x += period) {
      s += _at(env, x);
    }
    if (s > bestSum) {
      bestSum = s;
      bestPhase = ph;
    }
  }
  return TempoResult(
    bpm: bpm,
    confidence: confidence,
    beatMs: beatMs,
    firstBeatMs: bestPhase * hopMs,
  );
}

double _db(double linear) => 20 * math.log(linear + 1e-9) / math.ln10;

/// Silence trim, intro / outro and loudness from the RMS envelope.
StructureResult analyzeStructure(
  List<double> rms,
  double hopMs, {
  int? totalDurationMs,
  bool truncated = false,
}) {
  final n = rms.length;
  final analysedMs = (n * hopMs).round();
  final durationMs = totalDurationMs ?? analysedMs;
  StructureResult flat(int s, int e, double loud) => StructureResult(
    startMs: s,
    endMs: e,
    introEndMs: s,
    outroStartMs: e,
    loudnessDb: loud,
  );
  if (n == 0) return flat(0, durationMs, -60);

  var first = -1, last = -1;
  for (var i = 0; i < n; i++) {
    if (_db(rms[i]) > kSilenceDb) {
      if (first < 0) first = i;
      last = i;
    }
  }
  if (first < 0) return flat(0, durationMs, -60);

  final startMs = (first * hopMs).round();
  var endMs = ((last + 1) * hopMs).round();
  if (truncated) endMs = durationMs;
  if (endMs > durationMs) endMs = durationMs;
  if (endMs <= startMs)
    return flat(startMs, math.max(startMs, durationMs), -60);

  // Smoothed energy: centred moving average (4 s), shrinking at the edges.
  final half = math.max(1, (kSmoothMs / hopMs / 2).round());
  final prefix = List<double>.filled(n + 1, 0);
  for (var i = 0; i < n; i++) {
    prefix[i + 1] = prefix[i] + rms[i];
  }
  final smooth = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final lo = math.max(0, i - half);
    final hi = math.min(n, i + half + 1);
    smooth[i] = (prefix[hi] - prefix[lo]) / (hi - lo);
  }

  final activeEnd = math.min(n - 1, last);
  final active = <double>[for (var i = first; i <= activeEnd; i++) smooth[i]]
    ..sort();
  final median = active[active.length ~/ 2];
  final thr = median * kEnergyRatio;

  var introFrame = first;
  for (var i = first; i <= activeEnd; i++) {
    if (smooth[i] >= thr) {
      introFrame = i;
      break;
    }
  }
  var lastLoud = activeEnd;
  for (var i = activeEnd; i >= first; i--) {
    if (smooth[i] >= thr) {
      lastLoud = i;
      break;
    }
  }

  final span = endMs - startMs;
  var introEndMs = (introFrame * hopMs).round();
  introEndMs = introEndMs.clamp(
    startMs,
    startMs + (span * kMaxIntroFraction).round(),
  );
  var outroStartMs = truncated ? endMs : ((lastLoud + 1) * hopMs).round();
  outroStartMs = outroStartMs.clamp(
    endMs - (span * kMaxOutroFraction).round(),
    endMs,
  );

  var sumSq = 0.0;
  var count = 0;
  for (var i = first; i <= activeEnd; i++) {
    if (smooth[i] >= thr) {
      sumSq += rms[i] * rms[i];
      count++;
    }
  }
  final loud = count == 0 ? -60.0 : _db(math.sqrt(sumSq / count));

  return StructureResult(
    startMs: startMs,
    endMs: endMs,
    introEndMs: introEndMs,
    outroStartMs: outroStartMs,
    loudnessDb: loud,
  );
}
