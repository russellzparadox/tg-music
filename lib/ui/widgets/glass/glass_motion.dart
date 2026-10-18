import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../theme/expressive_motion.dart' show SpringCurve, reduceMotion;
import 'effects_scope.dart';

/// iOS-like motion for the Apple style: springs (mass 1, stiffness 300-420,
/// damping ratio ~0.84) and the small widgets that use them. Every widget here
/// honours "remove animations" and only runs finite animations, so tests can
/// `pumpAndSettle`.
abstract final class AppleMotion {
  /// Default spatial spring: quick with a hint of overshoot.
  static final SpringDescription spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 380,
    ratio: 0.84,
  );

  /// Softer, slower spring for big surfaces (tab bar minimise).
  static final SpringDescription soft = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 300,
    ratio: 0.86,
  );

  /// Snappy spring for press feedback.
  static final SpringDescription press = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 520,
    ratio: 0.8,
  );

  /// Curve form of [spring] for implicit animations (duration: `.duration`).
  static final SpringCurve curve = SpringCurve(stiffness: 380, damping: 0.84);

  /// Standard short fades.
  static const Duration fade = Duration(milliseconds: 250);
}

/// Runs [c] (an unbounded controller) to [target] on [spring], carrying the
/// current velocity so a retarget mid-flight stays smooth.
void springTo(
  AnimationController c,
  double target, {
  SpringDescription? spring,
  double velocity = 0,
}) {
  c.animateWith(
    SpringSimulation(
      spring ?? AppleMotion.spring,
      c.value,
      target,
      velocity == 0 ? c.velocity : velocity,
      snapToEnd: true,
    ),
  );
}

/// Animates a number toward [value] on a spring and hands the live value and
/// its velocity to [builder]. The value may overshoot slightly. With reduced
/// motion it jumps. Used for sliding thumbs and the tab bar minimise.
class SpringValue extends StatefulWidget {
  const SpringValue({
    super.key,
    required this.value,
    required this.builder,
    this.spring,
    this.child,
  });

  final double value;
  final SpringDescription? spring;
  final Widget? child;
  final Widget Function(
    BuildContext context,
    double value,
    double velocity,
    Widget? child,
  )
  builder;

  @override
  State<SpringValue> createState() => _SpringValueState();
}

class _SpringValueState extends State<SpringValue>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: widget.value,
  );

  @override
  void didUpdateWidget(SpringValue old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    if (reduceMotion(context)) {
      _c.value = widget.value;
    } else {
      springTo(_c, widget.value, spring: widget.spring);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (context, child) =>
        widget.builder(context, _c.value, _c.velocity, child),
  );
}

/// Press feedback for Apple tappables: the child springs down to [scale]
/// while a finger is on it and back up on release. Detection uses a raw
/// pointer [Listener], so the child's own gestures (InkWell, buttons) keep
/// working and a drag that turns into a scroll releases it. Give [onTap] /
/// [onLongPress] to make the whole area tappable. [builder] receives the
/// pressed flag (to brighten glass).
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    this.child,
    this.builder,
    this.onTap,
    this.onLongPress,
    this.scale = 0.96,
    this.enabled = true,
  }) : assert(child != null || builder != null);

  final Widget? child;
  final Widget Function(BuildContext context, bool pressed)? builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool enabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    value: 1,
    vsync: this,
  );
  bool _pressed = false;
  Offset? _down;

  void _set(bool pressed) {
    if (_pressed == pressed) return;
    setState(() => _pressed = pressed);
    if (reduceMotion(context)) {
      _c.value = 1;
      return;
    }
    springTo(_c, pressed ? widget.scale : 1, spring: AppleMotion.press);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget body = widget.builder != null
        ? widget.builder!(context, _pressed)
        : widget.child!;
    body = AnimatedBuilder(
      animation: _c,
      child: body,
      builder: (context, child) =>
          Transform.scale(scale: _c.value, child: child),
    );
    if (widget.onTap != null || widget.onLongPress != null) {
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        onLongPress: widget.enabled ? widget.onLongPress : null,
        child: body,
      );
    }
    if (!widget.enabled) return body;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (PointerDownEvent e) {
        _down = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        final d = _down;
        if (d != null && (e.position - d).distance > 14) _set(false);
      },
      onPointerUp: (_) {
        _down = null;
        _set(false);
      },
      onPointerCancel: (_) {
        _down = null;
        _set(false);
      },
      child: body,
    );
  }
}

/// Fade-and-rise on first appearance, staggered by [index]. Plays once per
/// [id] per route (so scrolling back to a row or rebuilding the list does not
/// replay it), only for the first rows, and never with reduced motion. The
/// controller is finite, so `pumpAndSettle` terminates; hidden tabs (muted
/// tickers) start when they are shown.
class StaggerIn extends StatefulWidget {
  const StaggerIn({super.key, required this.child, this.index = 0, this.id});

  final Widget child;

  /// Position in the list; later rows start a little later.
  final int index;

  /// Identity of the row, to play once; null plays once per State.
  final Object? id;

  /// Rows beyond this index just appear.
  static const int maxStaggered = 12;

  static final Expando<Set<Object>> _seen = Expando('StaggerIn');

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;
  Animation<double>? _a;
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final route = ModalRoute.of(context);
    final seen = route == null
        ? <Object>{}
        : (StaggerIn._seen[route] ??= <Object>{});
    final id = widget.id;
    final skip =
        reduceMotion(context) ||
        !context.heavyEffects ||
        widget.index >= StaggerIn.maxStaggered ||
        (id != null && seen.contains(id));
    if (id != null) seen.add(id);
    if (skip) return;
    final lag = widget.index * 40;
    final total = 380 + lag;
    final c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: total),
    );
    _c = c;
    _a = CurvedAnimation(
      parent: c,
      curve: Interval(lag / total, 1, curve: Curves.easeOutCubic),
    );
    c.forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    if (a == null) return widget.child;
    return AnimatedBuilder(
      animation: a,
      child: widget.child,
      builder: (context, child) {
        final v = a.value;
        if (v >= 1) return child!;
        return Opacity(
          opacity: v.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - v)),
            child: child,
          ),
        );
      },
    );
  }
}

/// Cross-fade with a scale pop for swapping a small glyph (play / pause).
class GlyphSwitcher extends StatelessWidget {
  const GlyphSwitcher({super.key, required this.child});

  /// Give the glyph a key that changes with its identity.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.4, end: 1).animate(anim),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// How stretched a sliding thumb is for a spring [velocity] (index units per
/// second): the leading edge runs ahead of the trailing edge like a droplet.
double dropletStretch(double velocity) => math.min(0.45, velocity.abs() * 0.07);
