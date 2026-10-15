import 'dart:math';

import '../core/models/track.dart';

/// The measurements AutoMix needs about one song (a subset of the stored
/// track analysis, same field names). All times are milliseconds.
class MixAnalysis {
  const MixAnalysis({
    required this.bpm,
    required this.bpmConfidence,
    required this.beatMs,
    required this.firstBeatMs,
    required this.startMs,
    required this.endMs,
    required this.introEndMs,
    required this.outroStartMs,
    required this.loudnessDb,
    required this.durationMs,
  });

  final num bpm;

  /// 0..1
  final num bpmConfidence;

  /// Beat period.
  final num beatMs;
  final num firstBeatMs;

  /// First and last non-silent moments.
  final num startMs;
  final num endMs;
  final num introEndMs;
  final num outroStartMs;
  final num loudnessDb;
  final num durationMs;
}

/// Looks up the analysis of a track, or null when there is none (yet).
typedef MixAnalysisLookup = Future<MixAnalysis?> Function(Track track);

/// How one automatic transition is played. Times of the outgoing song are on
/// its own timeline, times of the incoming song on its own.
class TransitionPlan {
  const TransitionPlan({
    required this.mixMs,
    required this.outStartMs,
    required this.inStartMs,
    required this.speed,
    required this.rampBackMs,
    required this.trimDb,
    required this.tempoMatched,
  });

  /// Length of the overlap.
  final int mixMs;

  /// Position in the outgoing song where the incoming one starts.
  final int outStartMs;

  /// Position in the incoming song where it starts.
  final int inStartMs;

  /// Starting speed of the incoming song (1.0 without a tempo match).
  final double speed;

  /// Length (in song time) of the ramp from [speed] back to 1.0 after the
  /// overlap; 0 when the speed is 1.
  final int rampBackMs;

  /// Volume trim of the incoming song in dB, within +-6.
  final double trimDb;
  final bool tempoMatched;

  int get outEndMs => outStartMs + mixMs;

  @override
  String toString() =>
      'TransitionPlan(mix ${mixMs}ms, out@$outStartMs, in@$inStartMs, '
      'speed $speed, ramp $rampBackMs, trim $trimDb dB)';
}

class AutoMix {
  AutoMix._();

  static const double minConfidence = 0.35;
  static const double tempoTolerance = 0.06;
  static const int minMixMs = 6000;
  static const int maxMixMs = 20000;
  static const int maxIntroSkipMs = 30000;
  static const double maxTrimDb = 6;

  /// The outgoing song holds full volume for this share of the overlap.
  static const double holdShare = 0.25;

  /// Drift (deck vs. plan) above which the deck speed is nudged.
  static const int driftToleranceMs = 40;
  static const double maxNudge = 0.02;

  /// Latency added when the main player takes over from the deck.
  static const int handoffLatencyMs = 80;

  /// Length of the final deck-to-main crossfade.
  static const int handoffFadeMs = 120;
}

/// Speed for the incoming song so its tempo matches the outgoing one, folding
/// half and double tempo, or null when they are not within 6 %.
double? matchedSpeed(num outBpm, num inBpm) {
  if (outBpm <= 0 || inBpm <= 0) return null;
  final r = outBpm / inBpm;
  double best = r;
  for (final c in [r * 2, r / 2]) {
    if ((c - 1).abs() < (best - 1).abs()) best = c;
  }
  return (best - 1).abs() <= AutoMix.tempoTolerance ? best : null;
}

double _beat(MixAnalysis a) {
  if (a.beatMs > 0) return a.beatMs.toDouble();
  if (a.bpm > 0) return 60000 / a.bpm;
  return 0;
}

double _snap(
  double t,
  MixAnalysis a,
  double unitBeats,
  num Function(double) fn,
) {
  final beat = _beat(a);
  if (beat <= 0) return t;
  final unit = beat * unitBeats;
  final first = a.firstBeatMs.toDouble();
  return (first + fn((t - first) / unit) * unit).toDouble();
}

/// Plans the overlap of [out] into [inn], or null when the songs are too short
/// to mix (callers fall back to a plain crossfade).
TransitionPlan? planTransition(MixAnalysis out, MixAnalysis inn) {
  final speed = matchedSpeed(out.bpm, inn.bpm);
  final confident = out.bpmConfidence >= AutoMix.minConfidence &&
      inn.bpmConfidence >= AutoMix.minConfidence;
  final matched = speed != null && confident;
  final tight = matched; // a mix of 8 bars needs a tempo match
  final outBeat = _beat(out) > 0 ? _beat(out) : 500.0;

  var mix = outBeat * (tight ? 32 : 16);
  mix = mix.clamp(AutoMix.minMixMs.toDouble(), AutoMix.maxMixMs.toDouble());
  double dur(MixAnalysis a) => a.durationMs > 0 ? a.durationMs.toDouble() : a.endMs.toDouble();
  mix = min(mix, 0.25 * min(dur(out), dur(inn)));
  if (mix < 2000) return null;
  final mixMs = mix.round();

  // Exit point.
  final outEnd = out.endMs > 0 ? out.endMs.toDouble() : dur(out);
  var outStart = out.outroStartMs > 0 ? out.outroStartMs.toDouble() : 0.0;
  if (outStart > 0) outStart = _snap(outStart, out, 4, (v) => v.round());
  if (outStart <= out.startMs || outEnd - outStart < mixMs) {
    outStart = _snap(outEnd - mixMs, out, 1, (v) => v.floorToDouble());
  }
  if (outStart < 0) return null;

  // Entry point.
  final first = _snap(inn.startMs.toDouble(), inn, 1, (v) => v.ceilToDouble());
  var inStart = max(first, 0.0);
  if (inn.introEndMs - inn.startMs >= mixMs * 1.5) {
    var cand = _snap(inn.introEndMs - mixMs, inn, 4, (v) => v.round());
    final cap = _snap(inStart + AutoMix.maxIntroSkipMs, inn, 4, (v) => v.floorToDouble());
    cand = min(cand, cap);
    if (cand > inStart) inStart = cand;
  }

  final s = matched ? speed : 1.0;
  final inBeat = _beat(inn);
  final ramp = (s - 1).abs() > 0.005 ? (inBeat > 0 ? inBeat : 500.0) * 32 : 0.0;
  final trim = (out.loudnessDb - inn.loudnessDb)
      .toDouble()
      .clamp(-AutoMix.maxTrimDb, AutoMix.maxTrimDb)
      .toDouble();
  return TransitionPlan(
    mixMs: mixMs,
    outStartMs: outStart.round(),
    inStartMs: inStart.round(),
    speed: s,
    rampBackMs: ramp.round(),
    trimDb: trim,
    tempoMatched: matched,
  );
}

/// Outgoing volume at overlap progress [t] (0..1): full for the first 25 %,
/// then an equal-power fade to silence.
double mixOutVolume(double t) {
  if (t <= AutoMix.holdShare) return 1.0;
  if (t >= 1) return 0.0;
  final u = (t - AutoMix.holdShare) / (1 - AutoMix.holdShare);
  return cos(u * pi / 2);
}

/// Incoming volume at overlap progress [t] (0..1), equal-power.
double mixInVolume(double t) => sin(t.clamp(0.0, 1.0) * pi / 2);

/// Speed multiplier of the incoming song [afterMs] (song time) after the
/// overlap ended: [TransitionPlan.speed] before, 1.0 once the ramp is done.
double mixSpeedAfter(TransitionPlan plan, num afterMs) {
  if (plan.rampBackMs <= 0 || afterMs >= plan.rampBackMs) return 1.0;
  if (afterMs <= 0) return plan.speed;
  final p = afterMs / plan.rampBackMs;
  return plan.speed + (1.0 - plan.speed) * p;
}

/// Linear gain for a trim in dB. Never above 1: the player cannot boost.
double mixTrimGain(double trimDb) =>
    min(1.0, pow(10, trimDb / 20).toDouble());

/// Speed factor that pulls a deck back on plan. [driftMs] is deck position
/// minus planned position (positive = deck ahead -> slow down). 1.0 within
/// the tolerance; at most 2 % otherwise.
double driftNudge(num driftMs) {
  if (driftMs.abs() <= AutoMix.driftToleranceMs) return 1.0;
  final n = min(AutoMix.maxNudge, driftMs.abs() / 2000);
  return driftMs > 0 ? 1.0 - n : 1.0 + n;
}
