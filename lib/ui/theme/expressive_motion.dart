import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// A [Curve] driven by a damped spring (M3 Expressive motion tokens).
///
/// Use [duration] as the animation duration: the spring is simulated until it
/// settles, and that time is mapped onto t = 0..1. Spatial springs overshoot
/// slightly (damping < 1); effects springs never overshoot (damping = 1).
class SpringCurve extends Curve {
  SpringCurve({required double stiffness, required double damping})
      : _spring = SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: stiffness,
          ratio: damping,
        ) {
    final sim = SpringSimulation(_spring, 0, 1, 0);
    var t = 0.0;
    while (t < 2.0 && !(sim.isDone(t))) {
      t += 1 / 120;
    }
    _settleSeconds = t.clamp(0.15, 2.0);
  }

  final SpringDescription _spring;
  late final double _settleSeconds;

  /// Time the spring needs to settle; pass as the animation duration.
  Duration get duration =>
      Duration(milliseconds: (_settleSeconds * 1000).round());

  @override
  double transformInternal(double t) =>
      SpringSimulation(_spring, 0, 1, 0).x(t * _settleSeconds);
}

/// M3 Expressive spring tokens.
abstract final class ExpressiveMotion {
  // Spatial: movement, size and shape changes. Slight overshoot.
  static final spatialFast = SpringCurve(stiffness: 1400, damping: 0.9);
  static final spatialDefault = SpringCurve(stiffness: 700, damping: 0.9);
  static final spatialSlow = SpringCurve(stiffness: 300, damping: 0.9);

  // Effects: color, opacity. Never overshoot.
  static final effectsFast = SpringCurve(stiffness: 3800, damping: 1);
  static final effectsDefault = SpringCurve(stiffness: 1600, damping: 1);
  static final effectsSlow = SpringCurve(stiffness: 800, damping: 1);
}

/// True when the user turned on "Remove animations" (or accessibility
/// navigation asks for it). Loops stop and springs become instant/cross-fades.
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;
