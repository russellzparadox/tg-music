import 'dart:math';

import '../core/models/track.dart';
import 'mix_fx.dart';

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

/// The DJ technique of one transition (chosen by the planner).
enum TransitionType {
  /// Long blend with a bass swap in the middle (tempo-matched songs).
  bassSwap,

  /// Filter sweep and echo out of the old song, new song opens up (songs that
  /// cannot be beat-mixed).
  filterEcho,

  /// One-bar cut on the downbeat (high energy into high energy).
  quickCut,
}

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
    this.type = TransitionType.bassSwap,
    this.outBeatMs = 500,
    this.inBeatMs = 500,
    this.preRollMs = 0,
    this.dj = false,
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

  /// The DJ technique, and the beat lengths its timeline is built from.
  final TransitionType type;
  final double outBeatMs;
  final double inBeatMs;

  /// How long before [outStartMs] the outgoing song's effects begin.
  final int preRollMs;

  /// A DJ-style transition: no volume fades, EQ swaps, echo outs and hard
  /// cuts on the beat, with generated sounds.
  final bool dj;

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
    String pct(num ms, MixAnalysis a) {
      final d = a.durationMs > 0 ? a.durationMs : a.endMs;
      return d > 0 ? '${(100 * ms / d).round()}%' : '?';
    }

    return 'style=${style?.name ?? '?'} type=${type.name}${dj ? '(dj)' : ''} '
        '${midSong ? 'dj-exit' : 'natural-exit'} '
        'exit=${outStartMs}ms (${pct(outStartMs, out)} of song) '
        'entry=${inStartMs}ms (${pct(inStartMs, inn)} of song) mix=${mixMs}ms '
        '(${f(bars)} bars) bpm ${f(out.bpm)}->${f(inn.bpm)} '
        'conf ${f(out.bpmConfidence, 2)}/${f(inn.bpmConfidence, 2)} '
        'key ${key(out)}->${key(inn)} speed=${f(speed, 4)} '
        'ramp=${rampBackMs}ms trim=${f(trimDb)}dB '
        '${tempoMatched ? 'tempo-matched' : 'no-tempo-match'} '
        'score=${f(score, 2)} fx: ${buildMixTimeline(this).summary(outStartMs)}';
  }
}

class AutoMix {
  AutoMix._();

  static const double minConfidence = 0.35;
  static const double tempoTolerance = 0.06;
  static const int minMixMs = 6000;

  /// Longest smooth overlap: the outgoing song should not linger.
  static const int maxMixMs = 12000;

  /// Longest bass-swap blend (16 bars at slow tempos).
  static const int maxBassSwapMs = 32000;
  static const int maxIntroSkipMs = 30000;

  /// Smooth never exits more than this long before the blend would end at the
  /// song's end, so a long soft outro is not cut away.
  static const int maxOutroLeadMs = 15000;
  static const double maxTrimDb = 6;

  /// Skews the crossover of the volume curves: above 1 the outgoing song
  /// stays near full volume for the first third of the overlap and the
  /// incoming one takes over late (a DJ's "hold, then swap").
  static const double curveSkew = 1.3;

  /// Drift (deck vs. plan) inside which the deck speed is left alone.
  static const int driftToleranceMs = 12;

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

  /// Length of the final deck-to-main crossfade. Both play the same audio,
  /// sample-aligned first (see [alignToleranceMs]), so it can be very short.
  static const int handoffFadeMs = 40;
  static const int handoffStepMs = 10;

  /// The deck starts this long before its entry point, silent, so it can be
  /// aligned to the main player sample-exactly before it is heard.
  static const int deckPreStartMs = 900;

  /// Two players count as aligned within this many ms.
  static const double alignToleranceMs = 3;

  /// The deck-to-main swap waits for the main player to be this close (ms),
  /// for at most [handoffAlignMaxMs]; the shift can cover [handoffAlignRangeMs].
  static const double handoffAlignOkMs = alignToleranceMs;
  static const int handoffAlignMaxMs = 6000;
  static const double handoffAlignRangeMs = 9000;

  /// Most alignment rounds (measure, shift, settle) per alignment.
  static const int alignRounds = 4;

  /// A player's heard position is only trusted this long after it started.
  static const int clockSettleMs = 250;

  /// DJ EQ swap: bars of the incoming song layered (bass cut) before the
  /// swap; the longer form for very good pairs.
  static const int djLayerBars = 2;
  static const int djLayerBarsLong = 4;

  /// Ease-back of the speed after the overlap: at least 8 bars, and at
  /// least this long per 1 % of speed deviation (about 0.4 %/s at most).
  static const int rampMsPerPercent = 2500;

  /// Effect batches are sent this long before their time (the native side
  /// starts them on their exact sample).
  static const int fxLeadMs = 30;

  /// Cancelling resets the effects over this long (never instantly).
  static const int cancelResetMs = 150;

  /// A phrase the incoming song's "strongest moment" must lie in.
  static const double maxEntryFraction = 0.70;

  /// DJ exits lie between these fractions of the outgoing song.
  static const double minExitFraction = 0.40;
  static const double maxExitFraction = 0.75;
  static const int minListenMs = 60000;

  /// Fallback phrase length when a song has no phrase marks.
  static const int chunkMs = 16000;

  /// Score above which a high-energy pair may use the quick cut.
  static const double quickCutScore = 8.5;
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
/// to mix (callers fall back to a plain crossfade). In [MixStyle.dj] the exit
/// and entry are mid-song (exit 40-75 % of the outgoing song, entry at the
/// incoming song's strongest phrase); in [MixStyle.smooth] the mix is at the
/// outgoing song's end. [allowQuickCut] lets a very good high-energy pair use
/// the one-bar cut (the caller limits it to one mix in three).
TransitionPlan? planTransition(
  MixAnalysis out,
  MixAnalysis inn, {
  MixStyle style = MixStyle.smooth,
  bool allowQuickCut = false,
}) {
  final base = _smoothPlan(out, inn);
  if (base == null || style == MixStyle.smooth) return base;
  return _djPlan(out, inn, allowQuickCut) ?? base;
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
  // Skipping the intro is the point of a mid-song entry; only the natural
  // plan is held to the old limit (it never exceeds it anyway).
  if (natural && skip > 45000) {
    score -= 3 * ((skip - 45000) / 15000).clamp(0.0, 4.0);
  }
  return score;
}

TransitionPlan? _smoothPlan(MixAnalysis out, MixAnalysis inn) {
  final speed = matchedSpeed(out.bpm, inn.bpm);
  final confident =
      out.bpmConfidence >= AutoMix.minConfidence &&
      inn.bpmConfidence >= AutoMix.minConfidence;
  final matched = speed != null && confident;
  final outBeat = _beat(out) > 0 ? _beat(out) : 500.0;

  var mix = outBeat * (matched ? 24 : 16);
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
  final leadFloor = outEnd - mixMs - AutoMix.maxOutroLeadMs;
  if (outStart < leadFloor) {
    outStart = _snap(leadFloor, out, 4, (v) => v.ceilToDouble());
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
    type: matched ? TransitionType.bassSwap : TransitionType.filterEcho,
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
  required TransitionType type,
  bool dj = false,
}) {
  // The filter/echo exit never beat-matches: the incoming song keeps its own
  // tempo.
  final s = matched && type != TransitionType.filterEcho ? speed! : 1.0;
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
    tempoMatched: matched && type != TransitionType.filterEcho,
    score: score,
    midSong: midSong,
    bars: mixMs / (outBeat * 4),
    type: type,
    outBeatMs: outBeat,
    inBeatMs: inBeat > 0 ? inBeat : 500.0,
    preRollMs: switch (type) {
      TransitionType.filterEcho => (outBeat * 8).round(),
      TransitionType.quickCut => dj ? (outBeat * 4).round() : 0,
      TransitionType.bassSwap => 0,
    },
    dj: dj,
  );
}

/// 16 s chunks standing in for phrases when a song has none.
List<PhraseMark> _chunks(MixAnalysis a) {
  final end = a.endMs > 0 ? a.endMs.toInt() : _dur(a).toInt();
  return [
    for (var t = a.startMs.toInt(); t < end; t += AutoMix.chunkMs)
      (startMs: t, energy: 0.5),
  ];
}

/// Mid-song to mid-song plan, or null when the outgoing song has no phrase
/// boundary between 40 % and 75 % (after 60 s of play) that leaves room for
/// the overlap.
TransitionPlan? _djPlan(MixAnalysis out, MixAnalysis inn, bool allowQuickCut) {
  final speed = matchedSpeed(out.bpm, inn.bpm);
  final grid =
      speed != null &&
      out.bpmConfidence >= AutoMix.minConfidence &&
      inn.bpmConfidence >= AutoMix.minConfidence;
  final outDur = _dur(out), inDur = _dur(inn);
  final outEnd = out.endMs > 0 ? out.endMs.toDouble() : outDur;
  final outBeat = _beat(out) > 0 ? _beat(out) : 500.0;
  final outPh = out.phrases.isNotEmpty ? out.phrases : _chunks(out);
  final inPh = inn.phrases.isNotEmpty ? inn.phrases : _chunks(inn);

  // Entry: the strongest phrase in the first 70 % of the incoming song.
  PhraseMark? strong;
  var strongIdx = -1;
  for (var i = 0; i < inPh.length; i++) {
    final p = inPh[i];
    if (p.startMs < inn.startMs ||
        p.startMs > AutoMix.maxEntryFraction * inDur) {
      continue;
    }
    if (strong == null || p.energy > strong.energy + 1e-9) {
      strong = p;
      strongIdx = i;
    }
  }
  if (strong == null) return null;
  int snapIn(double ms, double unitBeats, num Function(double) fn) =>
      grid ? _snap(ms, inn, unitBeats, fn).round() : ms.round();
  final strongMs = snapIn(
    strong.startMs.toDouble(),
    1,
    (v) => v.roundToDouble(),
  );

  // Exits: phrase boundaries in 40-75 % of the song, after 60 s of play.
  final minExit = max(
    AutoMix.minListenMs.toDouble(),
    AutoMix.minExitFraction * outDur,
  );
  final maxExit = AutoMix.maxExitFraction * outDur;
  TransitionPlan? best;
  var bestScore = double.negativeInfinity;
  for (var i = 0; i < outPh.length; i++) {
    final p = outPh[i];
    if (p.startMs < minExit || p.startMs > maxExit || p.startMs >= outEnd) {
      continue;
    }
    final prevE = i > 0 ? outPh[i - 1].energy : p.energy;
    final drop = prevE - p.energy;
    final exitMs = grid
        ? _snap(p.startMs.toDouble(), out, 1, (v) => v.roundToDouble()).round()
        : p.startMs;
    var score = _pairScore(
      out,
      inn,
      exitMs: exitMs,
      entryMs: strongMs,
      natural: false,
      dropBy: drop,
    );
    // Leave at the end of a high-energy phrase.
    score += prevE.clamp(0.0, 1.0) * 1.0;
    // ...and prefer the boundary that is followed by an energy drop.
    score += drop.clamp(0.0, 1.0) * 1.0;

    var type = grid ? TransitionType.bassSwap : TransitionType.filterEcho;
    if (grid &&
        allowQuickCut &&
        score >= AutoMix.quickCutScore &&
        prevE > 0.8 &&
        strong.energy > 0.8) {
      type = TransitionType.quickCut;
    }

    final bar = outBeat * 4;
    // DJ lengths (see [djTimeline]): the outgoing song is heard until the
    // cut; the rest of the overlap only lets its echo ring out.
    final layer = score >= 8 ? AutoMix.djLayerBarsLong : AutoMix.djLayerBars;
    final double mix = switch (type) {
      TransitionType.quickCut || TransitionType.filterEcho => 2 * bar,
      TransitionType.bassSwap => (layer + 2) * bar,
    };
    int entry;
    if (mix < 1500 || mix > 0.4 * min(outDur, inDur)) continue;
    if (exitMs + mix > outEnd) continue;
    if (type == TransitionType.bassSwap) {
      // Enter at the build, so the strongest phrase lands on the swap bar.
      final swap = (layer * bar).round();
      final s = speed!;
      final prevStart = strongIdx > 0
          ? inPh[strongIdx - 1].startMs
          : inn.startMs;
      final raw = strongMs - swap * s;
      entry = max(
        max(prevStart.toInt(), inn.startMs.toInt()),
        snapIn(raw, 4, (v) => v.roundToDouble()),
      );
      if (entry > strongMs) entry = strongMs;
    } else {
      entry = strongMs;
    }
    if (score <= bestScore) continue;
    bestScore = score;
    best = _build(
      out,
      inn,
      mixMs: mix.round(),
      outStart: exitMs,
      inStart: entry,
      matched: grid,
      speed: speed,
      score: score,
      midSong: true,
      type: type,
      dj: true,
    );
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

/// The gain of an incoming song given the planner's [trimDb] (relative to the
/// outgoing song) and the trim the outgoing song is held at. The product is
/// not clamped before the multiply, so a quieter song can lift the held trim
/// back up (only the result is capped at 1). Floored at -6 dB.
double chainedTrimGain(double trimDb, double heldTrim) => max(
  mixTrimGain(-AutoMix.maxTrimDb),
  min(1.0, pow(10, trimDb / 20).toDouble() * heldTrim),
);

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

// ---- Effect timelines ----

/// Which voice of a mix a batch of effect steps belongs to.
enum MixSide { out, inn }

/// Effect steps sent together at the outgoing song's position [atMs]
/// (absolute, in the outgoing song's time; may lie before the exit point for
/// a pre-roll).
class FxBatch {
  const FxBatch(this.atMs, this.side, this.steps);
  final int atMs;
  final MixSide side;
  final List<FxStep> steps;
}

/// A generated sound of a transition, at the outgoing song's position
/// [atMs] (absolute), on the outgoing voice.
class SfxCue {
  const SfxCue(this.atMs, this.kind, this.lengthMs, this.gain);
  final int atMs;
  final SfxKind kind;
  final int lengthMs;
  final double gain;
}

/// The neutral value of every ramped parameter.
const Map<FxParam, double> fxNeutral = {
  FxParam.gain: 1.0,
  FxParam.lowCutHz: 20.0,
  FxParam.highCutHz: 20000.0,
  FxParam.bassDb: 0.0,
  FxParam.echoWet: 0.0,
};

/// Bar line (in ms after the overlap start) nearest to the middle of the
/// overlap, where the bass swap happens.
int _swapOffsetMs(int mixMs, double bar) {
  if (bar <= 0 || mixMs < 2 * bar) return mixMs ~/ 2;
  final bars = max(1, (mixMs / bar / 2).round());
  return min((bars * bar).round(), mixMs - bar.round());
}

/// What a plan does to the two voices, as timed batches keyed to the outgoing
/// song's position. Built purely from the plan.
class MixTimeline {
  const MixTimeline(this.inInitial, this.batches, [this.sounds = const []]);

  /// Generated sounds, mixed into the outgoing voice.
  final List<SfxCue> sounds;

  /// Where the outgoing song stops being heard (outgoing time): its last
  /// gain step to 0 ends there.
  int? get outSilentAtMs {
    for (final b in batches.reversed) {
      if (b.side != MixSide.out) continue;
      for (final st in b.steps) {
        if (st.param == FxParam.gain && st.target == 0) {
          return b.atMs + st.rampMs;
        }
      }
    }
    return null;
  }

  /// Applied instantly to the deck before it is audible.
  final List<FxStep> inInitial;

  /// Sorted by [FxBatch.atMs].
  final List<FxBatch> batches;

  Iterable<FxBatch> forSide(MixSide side) =>
      batches.where((b) => b.side == side);

  /// Value of every parameter of [side] at outgoing position [atMs], with
  /// ramps evaluated (the deck's "current fx values" at the hand-off).
  Map<FxParam, double> stateAt(MixSide side, num atMs) {
    final value = Map<FxParam, double>.of(fxNeutral);
    // Per parameter: the running ramp.
    final seg = <FxParam, ({double from, FxStep step, int t0})>{};
    double eval(FxParam p, num t) {
      final g = seg[p];
      if (g == null) return value[p] ?? 0;
      final s = g.step;
      if (s.shape == FxShape.step) {
        return t >= g.t0 + s.rampMs ? s.target : g.from;
      }
      if (s.rampMs <= 0 || t >= g.t0 + s.rampMs) return s.target;
      if (t <= g.t0) return g.from;
      final x = (t - g.t0) / s.rampMs;
      switch (s.shape) {
        case FxShape.linear:
          return g.from + (s.target - g.from) * x;
        case FxShape.sCurve:
          return g.from + (s.target - g.from) * (x * x * (3 - 2 * x));
        case FxShape.eqIn:
          return g.from + (s.target - g.from) * sin(x * pi / 2);
        case FxShape.eqOut:
          return g.from + (s.target - g.from) * (1 - cos(x * pi / 2));
        case FxShape.exp:
          if (p == FxParam.lowCutHz || p == FxParam.highCutHz) {
            return exp(log(g.from) + (log(s.target) - log(g.from)) * x);
          }
          return g.from + (s.target - g.from) * x;
        case FxShape.step:
          return g.from;
      }
    }

    void apply(FxStep s, int t) {
      if (s.param == FxParam.echoMs) return;
      seg[s.param] = (from: eval(s.param, t), step: s, t0: t);
    }

    if (side == MixSide.inn) {
      for (final s in inInitial) {
        apply(s, -1 << 30);
      }
    }
    for (final b in batches) {
      if (b.side != side || b.atMs > atMs) continue;
      for (final s in b.steps) {
        apply(s, b.atMs);
      }
    }
    return {for (final p in fxNeutral.keys) p: eval(p, atMs)};
  }

  /// A short description for the diagnostics log: offsets are relative to the
  /// exit point.
  String summary([int outStartMs = 0]) {
    String f(double v) =>
        v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(2);
    String step(FxStep s) =>
        '${s.param.name}=${f(s.target)}'
        '${s.rampMs > 0 ? '/${s.rampMs}ms' : ''}'
        '${s.shape == FxShape.linear ? '' : ' ${s.shape.name}'}';
    final parts = <String>[];
    if (inInitial.isNotEmpty) {
      parts.add('in@init[${inInitial.map(step).join(', ')}]');
    }
    for (final b in batches) {
      parts.add(
        '${b.side.name}@${b.atMs - outStartMs}[${b.steps.map(step).join(', ')}]',
      );
    }
    for (final c in sounds) {
      parts.add('sfx@${c.atMs - outStartMs}[${c.kind.name}/${c.lengthMs}ms]');
    }
    return parts.join(' ');
  }
}

/// Builds the effect timeline of [p]. Batch times are absolute positions in
/// the outgoing song; pre-roll batches lie before [TransitionPlan.outStartMs].
MixTimeline buildMixTimeline(TransitionPlan p) {
  if (p.dj) return djTimeline(p);
  final beat = p.outBeatMs > 0 ? p.outBeatMs : 500.0;
  final bar = beat * 4;
  final m = p.mixMs;
  final t0 = p.outStartMs;
  final batches = <FxBatch>[];
  void add(MixSide side, int offset, List<FxStep> steps) =>
      batches.add(FxBatch(t0 + offset, side, steps));
  List<FxStep> initial;

  switch (p.type) {
    case TransitionType.bassSwap:
      final swap = _swapOffsetMs(m, bar);
      final inFade = max(1, min((4 * bar).round(), swap));
      final sweep = max(1, min((4 * bar).round(), m - swap));
      initial = const [
        FxStep(FxParam.gain, 0),
        FxStep(FxParam.bassDb, -40),
        FxStep(FxParam.lowCutHz, 120),
      ];
      add(MixSide.inn, 0, [
        FxStep(FxParam.gain, 1, rampMs: inFade, shape: FxShape.sCurve),
      ]);
      // The swap: a short smooth ramp on the bar line (no coefficient jump).
      add(MixSide.out, swap, const [
        FxStep(FxParam.bassDb, -40, rampMs: 100, shape: FxShape.sCurve),
      ]);
      add(MixSide.inn, swap, const [
        FxStep(FxParam.bassDb, 0, rampMs: 100, shape: FxShape.sCurve),
        FxStep(FxParam.lowCutHz, 20, rampMs: 100, shape: FxShape.sCurve),
      ]);
      add(MixSide.out, m - sweep, [
        FxStep(FxParam.lowCutHz, 1200, rampMs: sweep, shape: FxShape.exp),
        FxStep(FxParam.gain, 0, rampMs: sweep, shape: FxShape.sCurve),
      ]);
    case TransitionType.filterEcho:
      final two = max(1, min((2 * bar).round(), m ~/ 2));
      // Silent until the entry: the deck is prepared early (deckPreStartMs),
      // so an opening gain above 0 would be heard before the exit point.
      initial = const [FxStep(FxParam.highCutHz, 800), FxStep(FxParam.gain, 0)];
      add(MixSide.out, -two, [
        FxStep(FxParam.echoMs, beat),
        FxStep(FxParam.lowCutHz, 800, rampMs: two, shape: FxShape.exp),
        FxStep(FxParam.echoWet, 0.45, rampMs: two),
      ]);
      // Two different songs cross over the same time: equal power (cos / sin)
      // keeps the combined level flat; s-curves on both dip about 2 dB at the
      // middle.
      add(MixSide.out, 0, [
        FxStep(FxParam.gain, 0, rampMs: two, shape: FxShape.eqOut),
      ]);
      add(MixSide.inn, 0, [
        FxStep(FxParam.highCutHz, 20000, rampMs: two, shape: FxShape.exp),
        FxStep(FxParam.gain, 1, rampMs: two, shape: FxShape.eqIn),
      ]);
    case TransitionType.quickCut:
      initial = const [FxStep(FxParam.gain, 0)];
      add(MixSide.inn, 0, const [FxStep(FxParam.gain, 1, rampMs: 10)]);
      add(MixSide.out, 0, [
        FxStep(FxParam.lowCutHz, 1500, rampMs: m, shape: FxShape.exp),
      ]);
      add(MixSide.out, m ~/ 2, [
        FxStep(FxParam.gain, 0, rampMs: m - m ~/ 2, shape: FxShape.sCurve),
      ]);
  }
  batches.sort((a, b) => a.atMs.compareTo(b.atMs));
  return MixTimeline(initial, batches);
}

/// The DJ-style timeline of [p]: what a club DJ does on a two-channel mixer,
/// with no volume fades. Offsets below are from the exit downbeat, in bars of
/// the outgoing song.
///
/// - EQ swap (beat-matched): the incoming song drops in on the downbeat with
///   its bass killed, layered for [AutoMix.djLayerBars] bars, both channels
///   dipped a little for headroom. On the swap bar the basses trade places
///   in 40 ms (a reverse cymbal swells into it). The outgoing song thins out
///   (low cut sweep) and throws an echo for one bar, then its fader is cut
///   on the next downbeat; the echo rings out.
/// - Echo out (no beat match): over the two bars before the exit the
///   outgoing song is thinned and its echo rises under a riser; on the exit
///   downbeat it is cut, the echo rings out and the incoming song lands at
///   full volume on an impact.
/// - Quick cut (beat-matched, high energy): one bar of riser and low cut,
///   then a hard cut on the downbeat with an impact.
MixTimeline djTimeline(TransitionPlan p) {
  final beat = p.outBeatMs > 0 ? p.outBeatMs : 500.0;
  final bar = beat * 4;
  final t0 = p.outStartMs;
  final batches = <FxBatch>[];
  final sounds = <SfxCue>[];
  void add(MixSide side, num offset, List<FxStep> steps) =>
      batches.add(FxBatch(t0 + offset.round(), side, steps));
  void sound(num offset, SfxKind kind, num lengthMs, double gain) =>
      sounds.add(SfxCue(t0 + offset.round(), kind, lengthMs.round(), gain));
  final echoMs = min(1900.0, beat * 0.75); // dotted eighth
  // Impact rings out before the hand-off reloads the outgoing voice.
  final impactMs = min(1800, p.mixMs - 150);
  List<FxStep> initial;

  switch (p.type) {
    case TransitionType.bassSwap:
      final swap = (p.mixMs / bar).round() - 2; // layered bars (see _djPlan)
      final swapMs = max(1, swap) * bar;
      final cutMs = swapMs + bar;
      initial = const [
        FxStep(FxParam.gain, 0),
        FxStep(FxParam.bassDb, -40),
        FxStep(FxParam.lowCutHz, 160),
      ];
      final half = max(10, (beat / 2).round());
      // Both songs dip about 3 dB while layered (sum of amplitude 1.47, not
      // 1.73), so the two masters do not clip in the mixer.
      add(MixSide.inn, 0, [
        FxStep(FxParam.gain, 0.72, rampMs: half, shape: FxShape.sCurve),
      ]);
      add(MixSide.out, 0, [
        FxStep(FxParam.gain, 0.75, rampMs: half, shape: FxShape.sCurve),
      ]);
      sound(swapMs - bar, SfxKind.swell, bar, 0.7);
      add(MixSide.out, swapMs, const [
        FxStep(FxParam.bassDb, -40, rampMs: 40, shape: FxShape.sCurve),
        FxStep(FxParam.lowCutHz, 160, rampMs: 40, shape: FxShape.sCurve),
      ]);
      add(MixSide.inn, swapMs, const [
        FxStep(FxParam.bassDb, 0, rampMs: 40, shape: FxShape.sCurve),
        FxStep(FxParam.lowCutHz, 20, rampMs: 40, shape: FxShape.sCurve),
        FxStep(FxParam.gain, 1, rampMs: 40, shape: FxShape.sCurve),
      ]);
      add(MixSide.out, swapMs + 40, [
        FxStep(FxParam.echoMs, echoMs),
        FxStep(
          FxParam.lowCutHz,
          900,
          rampMs: (bar - 40).round(),
          shape: FxShape.exp,
        ),
      ]);
      add(MixSide.out, cutMs - beat, [
        FxStep(FxParam.echoWet, 0.4, rampMs: beat.round()),
      ]);
      add(MixSide.out, cutMs, const [FxStep(FxParam.gain, 0, rampMs: 25)]);
    case TransitionType.filterEcho:
      final pre = 2 * bar;
      initial = const [FxStep(FxParam.gain, 0)];
      add(MixSide.out, -pre, [
        FxStep(FxParam.echoMs, echoMs),
        FxStep(FxParam.lowCutHz, 400, rampMs: pre.round(), shape: FxShape.exp),
        FxStep(FxParam.echoWet, 0.35, rampMs: pre.round()),
      ]);
      add(MixSide.out, -beat, [
        FxStep(FxParam.echoWet, 0.55, rampMs: beat.round()),
      ]);
      sound(-pre, SfxKind.riser, pre, 0.8);
      add(MixSide.out, 0, const [FxStep(FxParam.gain, 0, rampMs: 15)]);
      add(MixSide.inn, 0, const [FxStep(FxParam.gain, 1, rampMs: 8)]);
      sound(0, SfxKind.impact, impactMs, 0.9);
    case TransitionType.quickCut:
      initial = const [FxStep(FxParam.gain, 0)];
      add(MixSide.out, -bar, [
        FxStep(FxParam.lowCutHz, 600, rampMs: bar.round(), shape: FxShape.exp),
      ]);
      sound(-bar, SfxKind.riser, bar, 0.7);
      add(MixSide.out, 0, const [FxStep(FxParam.gain, 0, rampMs: 10)]);
      add(MixSide.inn, 0, const [FxStep(FxParam.gain, 1, rampMs: 8)]);
      sound(0, SfxKind.impact, impactMs, 1.0);
  }
  batches.sort((a, b) => a.atMs.compareTo(b.atMs));
  sounds.sort((a, b) => a.atMs.compareTo(b.atMs));
  return MixTimeline(initial, batches, sounds);
}
