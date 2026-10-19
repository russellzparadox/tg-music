import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../audio/track_analysis.dart';

/// Share of a beat over which the pulse decays after the beat.
const double beatDecayFraction = 0.4;

/// Fast attack: the pulse rises over this many ms just before a beat (never
/// more than a tenth of the beat).
const double beatAttackMs = 30;

/// Fallback breathing (no analysis yet): frequency and peak of the pulse.
const double breathHz = 0.5;
const double breathPeak = 0.12;

/// The halo turns once per this many ms of playback.
const double haloTurnMs = 24000;

/// Pulse 0..1 at [positionMs] for the song's beat grid.
///
/// It peaks at 1 on each beat (beat k at `firstBeatMs + k * beatMs`), rises
/// quickly before the beat and decays exponentially over [beatDecayFraction]
/// of the beat. The peak is scaled by the phrase energy at that moment, and the
/// result is 0 before `startMs` and after `endMs`.
///
/// With no [analysis] yet, it breathes gently at [breathHz] instead.
double beatPulse(int positionMs, TrackAnalysis? analysis) {
  if (analysis == null) return breathingPulse(positionMs);
  if (positionMs < analysis.startMs || positionMs > analysis.endMs) return 0;
  final beat = analysis.beatMs;
  if (!beat.isFinite || beat <= 0) return 0;

  // Distance from the nearest beat, in [-beat / 2, beat / 2].
  final k = ((positionMs - analysis.firstBeatMs) / beat).round();
  final d = positionMs - (analysis.firstBeatMs + k * beat);

  double shape;
  if (d < 0) {
    final attack = math.min(beatAttackMs, beat * 0.1);
    shape = d > -attack ? 1 + d / attack : 0;
  } else {
    final window = beat * beatDecayFraction;
    if (d >= window) {
      shape = 0;
    } else {
      // Exponential decay, normalised so it reaches exactly 0 at the window end.
      final tau = window / 4;
      final end = math.exp(-window / tau);
      shape = (math.exp(-d / tau) - end) / (1 - end);
    }
  }
  return (shape * phraseEnergyAt(positionMs, analysis)).clamp(0.0, 1.0);
}

/// The gentle fallback pulse: 0..[breathPeak] at [breathHz].
double breathingPulse(int positionMs) =>
    breathPeak *
    (0.5 + 0.5 * math.sin(2 * math.pi * breathHz * positionMs / 1000));

/// Energy 0..1 of the phrase playing at [positionMs] (the last phrase that has
/// started). Songs without phrases count as full energy.
double phraseEnergyAt(int positionMs, TrackAnalysis analysis) {
  if (analysis.phrases.isEmpty) return 1;
  AnalysisPhrase? current;
  for (final p in analysis.phrases) {
    if (p.startMs <= positionMs &&
        (current == null || p.startMs >= current.startMs)) {
      current = p;
    }
  }
  return (current ?? analysis.phrases.first).energy.clamp(0.0, 1.0);
}

/// Where playback is now, extrapolated from the last reported [anchorMs] by
/// [elapsedMs] of wall time. Extrapolation stops after [maxExtrapolateMs] so a
/// stalled player does not run ahead.
int extrapolatePositionMs(
  int anchorMs,
  double elapsedMs, {
  double maxExtrapolateMs = 400,
}) => anchorMs + math.min(math.max(elapsedMs, 0), maxExtrapolateMs).round();

/// One frame of the beat clock.
class BeatFrame {
  const BeatFrame({this.pulse = 0, this.energy = 1, this.turns = 0});

  /// Beat pulse 0..1 (see [beatPulse]).
  final double pulse;

  /// Phrase energy 0..1 at this moment.
  final double energy;

  /// Slow rotation phase in turns (0..1), one turn per [haloTurnMs].
  final double turns;

  static const BeatFrame still = BeatFrame();

  /// Close enough that listeners need not be told.
  bool closeTo(BeatFrame o) =>
      (pulse - o.pulse).abs() < 0.002 &&
      (energy - o.energy).abs() < 0.01 &&
      (turns - o.turns).abs() < 0.002;
}

final ValueNotifier<BeatFrame> _stillFrame = ValueNotifier(BeatFrame.still);

/// Drives the beat effects of the player under it.
///
/// It keeps the last reported playback position, extrapolates it with a
/// [Ticker] while playing, and publishes a [BeatFrame]. The ticker runs only
/// while [playing], so a paused player schedules no frames. Effects read the
/// frame with `BeatClock.of(context)`; they are present only when
/// [BeatClock.isActive] is true.
class BeatClock extends StatefulWidget {
  const BeatClock({
    super.key,
    required this.positionMs,
    required this.playing,
    required this.analysis,
    required this.active,
    this.reduceMotion = false,
    required this.child,
  });

  /// The last position the player reported, in ms.
  final int positionMs;
  final bool playing;

  /// Null while the song is not analysed yet (the fallback breathing runs).
  final TrackAnalysis? analysis;

  /// The effect is on (setting on and Effects not Off).
  final bool active;

  /// Reduced motion: the effects stay in place but do not move.
  final bool reduceMotion;

  final Widget child;

  /// True when the effect is on under this context.
  static bool isActive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BeatScope>()?.active ?? false;

  /// The frame listenable under this context; still when there is none.
  static ValueListenable<BeatFrame> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BeatScope>()?.frame ??
      _stillFrame;

  @override
  State<BeatClock> createState() => _BeatClockState();
}

class _BeatClockState extends State<BeatClock>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => _publish());
  final ValueNotifier<BeatFrame> _frame = ValueNotifier(BeatFrame.still);
  final Stopwatch _watch = Stopwatch();

  /// The last reported position and when (stopwatch ms) it arrived.
  int _anchorMs = 0;
  double _anchorAt = 0;

  bool get _ticking => widget.active && !widget.reduceMotion && widget.playing;

  @override
  void initState() {
    super.initState();
    _watch.start();
    _anchor(widget.positionMs);
    _sync();
  }

  void _anchor(int ms) {
    _anchorMs = ms;
    _anchorAt = _watch.elapsedMicroseconds / 1000.0;
  }

  /// Starts or stops the ticker to match [_ticking], then publishes.
  void _sync() {
    if (_ticking) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
    _publish();
  }

  void _publish() {
    if (!widget.active) {
      _set(BeatFrame.still);
      return;
    }
    final now = _ticking
        ? extrapolatePositionMs(
            _anchorMs,
            _watch.elapsedMicroseconds / 1000.0 - _anchorAt,
          )
        : _anchorMs;
    final a = widget.analysis;
    _set(
      BeatFrame(
        pulse: beatPulse(now, a),
        energy: a == null ? 1 : phraseEnergyAt(now, a),
        turns: (now / haloTurnMs) % 1,
      ),
    );
  }

  void _set(BeatFrame f) {
    if (!_frame.value.closeTo(f)) _frame.value = f;
  }

  @override
  void didUpdateWidget(BeatClock old) {
    super.didUpdateWidget(old);
    if (old.positionMs != widget.positionMs || old.playing != widget.playing) {
      _anchor(widget.positionMs);
    }
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _watch.stop();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _BeatScope(active: widget.active, frame: _frame, child: widget.child);
}

class _BeatScope extends InheritedWidget {
  const _BeatScope({
    required this.active,
    required this.frame,
    required super.child,
  });

  final bool active;
  final ValueListenable<BeatFrame> frame;

  @override
  bool updateShouldNotify(_BeatScope old) =>
      old.active != active || old.frame != frame;
}
