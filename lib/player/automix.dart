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
    this.phrases = const [],
    this.keyIndex = -1,
    this.keyConfidence = 0,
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

  /// Phrase boundaries (8 bars) with their normalised energy 0..1.
  final List<PhraseMark> phrases;

  /// 0-11 major C..B, 12-23 minor C..B; -1 when unknown.
  final int keyIndex;
  final num keyConfidence;
}

typedef PhraseMark = ({int startMs, double energy});

/// How AutoMix picks exit and entry points.
enum MixStyle { smooth, dj }

/// Where the next song comes from.
enum NextSongMode { followQueue, autoMixChoose }

/// Camelot wheel position of [keyIndex] (0-23): number 1..12 and whether it
/// is a major key ("B"), or null when unknown.
({int number, bool major})? camelotOf(int keyIndex) {
  if (keyIndex < 0 || keyIndex > 23) return null;
  final major = keyIndex < 12;
  final pc = keyIndex % 12;
  final majorPc = major ? pc : (pc + 3) % 12; // relative major
  final n = (8 + 7 * majorPc) % 12;
  return (number: n == 0 ? 12 : n, major: major);
}

/// Same key, one step on the wheel, or relative major/minor.
bool keysCompatible(int a, int b) {
  final x = camelotOf(a), y = camelotOf(b);
  if (x == null || y == null) return false;
  if (x.number == y.number) return true; // same key or relative
  if (x.major != y.major) return false;
  final d = (x.number - y.number).abs();
  return d == 1 || d == 11;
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
    this.score = 0,
    this.midSong = false,
    this.bars = 0,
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

  /// How well the pair mixes (higher is better), used to compare pairs.
  final double score;

  /// A DJ exit before the outgoing song's natural outro.
  final bool midSong;

  /// Length of the overlap in bars of the outgoing grid (0 when unknown).
  final double bars;

  int get outEndMs => outStartMs + mixMs;

  @override
  String toString() =>
      'TransitionPlan(mix ${mixMs}ms, out@$outStartMs, in@$inStartMs, '
      'speed $speed, ramp $rampBackMs, trim $trimDb dB)';

  /// One line for the diagnostics log: everything needed to tune the planner
  /// from a device log.
  String describe(MixAnalysis out, MixAnalysis inn, {MixStyle? style}) {
    String key(MixAnalysis a) {
      final c = camelotOf(a.keyIndex);
      if (c == null) return '?';
      return '${c.number}${c.major ? 'B' : 'A'}';
    }

    String f(num v, [int d = 1]) => v.toStringAsFixed(d);
    return 'style=${style?.name ?? '?'} ${midSong ? 'dj-exit' : 'natural-exit'} '
        'exit=${outStartMs}ms entry=${inStartMs}ms mix=${mixMs}ms '
        '(${f(bars)} bars) bpm ${f(out.bpm)}->${f(inn.bpm)} '
        'conf ${f(out.bpmConfidence, 2)}/${f(inn.bpmConfidence, 2)} '
        'key ${key(out)}->${key(inn)} speed=${f(speed, 4)} '
        'ramp=${rampBackMs}ms trim=${f(trimDb)}dB '
        '${tempoMatched ? 'tempo-matched' : 'no-tempo-match'} '
        'score=${f(score, 2)}';
  }
}

class AutoMix {
  AutoMix._();

  static const double minConfidence = 0.35;
  static const double tempoTolerance = 0.06;
  static const int minMixMs = 6000;
  static const int maxMixMs = 20000;
  static const int maxIntroSkipMs = 30000;
  static const double maxTrimDb = 6;

  /// Skews the crossover of the volume curves: above 1 the outgoing song
  /// stays near full volume for the first third of the overlap and the
  /// incoming one takes over late (a DJ's "hold, then swap").
  static const double curveSkew = 1.3;

  /// Drift (deck vs. plan) inside which the deck speed is left alone.
  static const int driftToleranceMs = 40;

  /// Largest speed nudge (1.5 %). With the tempo match (at most 6 %) the deck
  /// never runs more than about 7.6 % off the user's speed.
  static const double maxNudge = 0.015;

  /// Most the nudge may change per tick, so the speed glides.
  static const double nudgeSlewPerTick = 0.0015;

  /// Drift correction starts this long after the deck started: its position
  /// is an estimate until the platform has reported the first frames.
  static const int driftSettleMs = 300;

  /// The deck is started this much before the exit point to cover its
  /// start-up latency.
  static const int deckStartLeadMs = 40;

  /// Latency added when the main player takes over from the deck.
  static const int handoffLatencyMs = 80;

  /// Length of the final deck-to-main crossfade, in steps of
  /// [handoffStepMs]. Short, because both play the same audio and any
  /// misalignment sounds like phasing while they overlap.
  static const int handoffFadeMs = 160;
  static const int handoffStepMs = 10;

  /// Ease-back of the speed after the overlap: at least 8 bars, and at
  /// least this long per 1 % of speed deviation (about 0.4 %/s at most).
  static const int rampMsPerPercent = 2500;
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
/// to mix (callers fall back to a plain crossfade). In [MixStyle.dj] it may
/// pick phrase boundaries anywhere in the songs; without a good pair it
/// returns the smooth plan.
TransitionPlan? planTransition(
  MixAnalysis out,
  MixAnalysis inn, {
  MixStyle style = MixStyle.smooth,
}) {
  final base = _smoothPlan(out, inn);
  if (base == null || style == MixStyle.smooth) return base;
  return _djPlan(out, inn, base) ?? base;
}

double _energyAt(MixAnalysis a, num ms) {
  PhraseMark? hit;
  for (final p in a.phrases) {
    if (p.startMs <= ms) hit = p;
  }
  return hit?.energy ?? 0.5;
}

double _dur(MixAnalysis a) =>
    a.durationMs > 0 ? a.durationMs.toDouble() : a.endMs.toDouble();

/// Pair score: tempo (strongest), key, energy continuity, an energy drop at
/// the exit, minus the penalties for cutting too much of the outgoing song or
/// skipping too much of the incoming one.
double _pairScore(
  MixAnalysis out,
  MixAnalysis inn, {
  required int exitMs,
  required int entryMs,
  required bool natural,
  double? dropBy,
}) {
  final speed = matchedSpeed(out.bpm, inn.bpm);
  final confident =
      out.bpmConfidence >= AutoMix.minConfidence &&
      inn.bpmConfidence >= AutoMix.minConfidence;
  var score = speed == null ? 0.0 : (confident ? 4.0 : 1.5);
  if (out.keyConfidence >= 0.4 &&
      inn.keyConfidence >= 0.4 &&
      keysCompatible(out.keyIndex, inn.keyIndex)) {
    score += 2.0;
  }
  final exitE = _energyAt(out, exitMs);
  final entryE = _energyAt(inn, entryMs);
  final d = (exitE - entryE).abs();
  // A quiet intro under a loud outro counts for less than the reverse.
  score += 2.0 * (1 - (entryE < exitE ? 0.5 * d : d));
  if (!natural) score += ((dropBy ?? 0) * 2).clamp(0.0, 1.0);
  final beat = _beat(out) > 0 ? _beat(out) : 500.0;
  if (natural || exitMs >= 16 * 4 * beat) score += 0.3;
  if (natural) score += 0.3;
  final outDur = _dur(out);
  final cut = outDur > 0 ? (out.endMs - exitMs) / outDur : 0.0;
  if (cut > 0.6) score -= (cut - 0.6) * 10;
  final skip = entryMs - inn.startMs;
  if (skip > 45000) score -= 3 * ((skip - 45000) / 15000).clamp(0.0, 4.0);
  return score;
}

TransitionPlan? _smoothPlan(MixAnalysis out, MixAnalysis inn) {
  final speed = matchedSpeed(out.bpm, inn.bpm);
  final confident =
      out.bpmConfidence >= AutoMix.minConfidence &&
      inn.bpmConfidence >= AutoMix.minConfidence;
  final matched = speed != null && confident;
  final outBeat = _beat(out) > 0 ? _beat(out) : 500.0;

  var mix = outBeat * (matched ? 32 : 16);
  mix = mix.clamp(AutoMix.minMixMs.toDouble(), AutoMix.maxMixMs.toDouble());
  mix = min(mix, 0.25 * min(_dur(out), _dur(inn)));
  if (mix < 2000) return null;
  final mixMs = mix.round();

  // Exit point.
  final outEnd = out.endMs > 0 ? out.endMs.toDouble() : _dur(out);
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
    var cand = _snap(
      (inn.introEndMs - mixMs).toDouble(),
      inn,
      4,
      (v) => v.round(),
    );
    final cap = _snap(
      inStart + AutoMix.maxIntroSkipMs,
      inn,
      4,
      (v) => v.floorToDouble(),
    );
    cand = min(cand, cap);
    if (cand > inStart) inStart = cand;
  }
  return _build(
    out,
    inn,
    mixMs: mixMs,
    outStart: outStart.round(),
    inStart: inStart.round(),
    matched: matched,
    speed: speed,
    score: _pairScore(
      out,
      inn,
      exitMs: outStart.round(),
      entryMs: inStart.round(),
      natural: true,
    ),
    midSong: false,
  );
}

TransitionPlan _build(
  MixAnalysis out,
  MixAnalysis inn, {
  required int mixMs,
  required int outStart,
  required int inStart,
  required bool matched,
  required double? speed,
  required double score,
  required bool midSong,
}) {
  final s = matched ? speed! : 1.0;
  final inBeat = _beat(inn);
  // Eight bars of the incoming grid, and slow enough for the deviation:
  // never more than ~0.4 % speed change per second.
  final dev = (s - 1).abs();
  final ramp = dev > 0.005
      ? max(
          (inBeat > 0 ? inBeat : 500.0) * 32,
          dev * 100 * AutoMix.rampMsPerPercent,
        )
      : 0.0;
  final outBeat = _beat(out) > 0 ? _beat(out) : 500.0;
  final trim = (out.loudnessDb - inn.loudnessDb)
      .toDouble()
      .clamp(-AutoMix.maxTrimDb, AutoMix.maxTrimDb)
      .toDouble();
  return TransitionPlan(
    mixMs: mixMs,
    outStartMs: outStart,
    inStartMs: inStart,
    speed: s,
    rampBackMs: ramp.round(),
    trimDb: trim,
    tempoMatched: matched,
    score: score,
    midSong: midSong,
    bars: mixMs / (outBeat * 4),
  );
}

/// Minimum score for a DJ pair to replace the smooth plan, and how far above
/// the smooth plan's own score it must be. Leaving a song early is a bigger
/// decision than mixing at its end, so it has to be clearly better.
const double djThreshold = 6.0;
const double djMargin = 0.25;

TransitionPlan? _djPlan(MixAnalysis out, MixAnalysis inn, TransitionPlan base) {
  final speed = matchedSpeed(out.bpm, inn.bpm);
  final matched = base.tempoMatched;
  // A mid-song exit only makes sense on a trusted beat grid: both tempos
  // known with confidence and within range. Otherwise stay smooth.
  if (!matched || speed == null) return null;
  if (out.phrases.isEmpty && inn.phrases.isEmpty) return null;
  final outEnd = out.endMs > 0 ? out.endMs.toInt() : _dur(out).toInt();
  final minExit = max(60000.0, 0.45 * _dur(out));

  // Exit candidates: phrase boundaries after the minimum listening time.
  final exits = <({int ms, double drop})>[];
  for (var i = 0; i < out.phrases.length; i++) {
    final p = out.phrases[i];
    if (p.startMs < minExit || p.startMs >= outEnd) continue;
    final prev = i > 0 ? out.phrases[i - 1].energy : p.energy;
    // Phrase marks sit on the grid already; snapping only removes rounding.
    final ms = _snap(p.startMs.toDouble(), out, 1, (v) => v.roundToDouble());
    exits.add((ms: ms.round(), drop: prev - p.energy));
  }
  // Entry candidates: the start, the end of the intro, and phrase boundaries
  // in the first half.
  final entries = <int>{base.inStartMs};
  if (inn.introEndMs > inn.startMs) {
    final e = _snap(inn.introEndMs.toDouble(), inn, 4, (v) => v.round());
    if (e <= 0.5 * _dur(inn)) entries.add(e.round());
  }
  for (final p in inn.phrases) {
    if (p.startMs >= inn.startMs && p.startMs <= 0.5 * _dur(inn)) {
      entries.add(
        _snap(p.startMs.toDouble(), inn, 1, (v) => v.roundToDouble()).round(),
      );
    }
  }

  TransitionPlan? best;
  var bestScore = max(base.score + djMargin, djThreshold) - 1e-9;
  for (final x in exits) {
    for (final e in entries) {
      final score = _pairScore(
        out,
        inn,
        exitMs: x.ms,
        entryMs: e,
        natural: false,
        dropBy: x.drop,
      );
      if (score <= bestScore) continue;
      final beats = matched ? (score >= 9 ? 64 : (score >= 7 ? 32 : 16)) : 16;
      var mix = (_beat(out) > 0 ? _beat(out) : 500.0) * beats;
      mix = mix.clamp(AutoMix.minMixMs.toDouble(), AutoMix.maxMixMs.toDouble());
      mix = min(mix, 0.25 * min(_dur(out), _dur(inn)));
      if (mix < 2000 || x.ms + mix > outEnd) continue;
      bestScore = score;
      best = _build(
        out,
        inn,
        mixMs: mix.round(),
        outStart: x.ms,
        inStart: e,
        matched: matched,
        speed: speed,
        score: score,
        midSong: true,
      );
    }
  }
  return best;
}

/// How well [inn] follows [out] (higher is better), or null when they cannot
/// be mixed. Used to choose the next song.
double? transitionScore(
  MixAnalysis out,
  MixAnalysis inn, {
  MixStyle style = MixStyle.dj,
}) => planTransition(out, inn, style: style)?.score;

/// Crossover position for overlap progress [t] (0..1): a smoothstep of a
/// skewed t, so both gains start and end with zero slope (no click when a
/// voice starts or stops) and the swap happens after the middle.
double _crossover(double t) {
  final x = pow(t.clamp(0.0, 1.0), AutoMix.curveSkew).toDouble();
  return x * x * (3 - 2 * x);
}

/// Outgoing volume at overlap progress [t] (0..1). Exactly equal-power with
/// [mixInVolume] (out^2 + in^2 = 1): near full volume for the first third,
/// then fading to silence.
double mixOutVolume(double t) {
  if (t <= 0) return 1.0;
  if (t >= 1) return 0.0;
  return cos(_crossover(t) * pi / 2);
}

/// Incoming volume at overlap progress [t] (0..1), equal-power.
double mixInVolume(double t) {
  if (t <= 0) return 0.0;
  if (t >= 1) return 1.0;
  return sin(_crossover(t) * pi / 2);
}

/// Speed multiplier of the incoming song [afterMs] (song time) after the
/// overlap ended: [TransitionPlan.speed] before, 1.0 once the ramp is done.
/// Eased (zero slope at both ends) so the tempo never kinks.
double mixSpeedAfter(TransitionPlan plan, num afterMs) {
  if (plan.rampBackMs <= 0 || afterMs >= plan.rampBackMs) return 1.0;
  if (afterMs <= 0) return plan.speed;
  final p = 0.5 - 0.5 * cos(afterMs / plan.rampBackMs * pi);
  return plan.speed + (1.0 - plan.speed) * p;
}

/// Linear gain for a trim in dB. Never above 1: the player cannot boost.
double mixTrimGain(double trimDb) => min(1.0, pow(10, trimDb / 20).toDouble());

/// Speed factor that pulls a deck back on plan. [driftMs] is deck position
/// minus planned position (positive = deck ahead -> slow down). 1.0 within
/// the tolerance, then growing smoothly (no jump at the edge) up to
/// [AutoMix.maxNudge].
double driftNudge(num driftMs) {
  final excess = driftMs.abs() - AutoMix.driftToleranceMs;
  if (excess <= 0) return 1.0;
  final n = min(AutoMix.maxNudge, excess / 3000);
  return driftMs > 0 ? 1.0 - n : 1.0 + n;
}
