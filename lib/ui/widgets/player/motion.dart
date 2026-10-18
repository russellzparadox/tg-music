import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../theme/expressive_motion.dart';
import '../glass/effects_scope.dart';

/// iOS-like spring used across the Apple player: stiffness ~300-400 and a
/// damping ratio of ~0.8-0.86 (a hint of overshoot).
SpringDescription iosSpring({double stiffness = 340, double ratio = 0.82}) =>
    SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: stiffness,
      ratio: ratio,
    );

/// Tests set this to run the endless ambient motion (marquee, drifting
/// background, breathing dots) that is otherwise off under `flutter_test`, so
/// `pumpAndSettle` keeps working in every other test.
bool debugForceAmbientMotion = false;

/// Whether endless ambient motion may run: not with "remove animations" on and
/// not under the Flutter test binding (unless [debugForceAmbientMotion]).
/// (While the screen is hidden the tickers are muted by TickerMode anyway.)
bool ambientMotionEnabled(BuildContext context) =>
    !reduceMotion(context) &&
    context.extraMotion &&
    (debugForceAmbientMotion ||
        !WidgetsBinding.instance.runtimeType.toString().contains('Test'));

/// Curve version of [iosSpring] for implicit animations and scroll jumps.
final SpringCurve iosSpringCurve = SpringCurve(stiffness: 340, damping: 0.86);

/// Scales [child] to [scale] with a spring, keeping the velocity when the
/// target changes mid-flight (so a quick pause/play never jumps). A low
/// [damping] ratio overshoots like iOS does when artwork pops back up.
/// Snaps with no animation when the user asked to remove animations.
class SpringScale extends StatefulWidget {
  const SpringScale({
    super.key,
    required this.scale,
    required this.child,
    this.alignment = Alignment.center,
    this.stiffness = 320,
    this.damping = 0.6,
  });

  final double scale;
  final Widget child;
  final Alignment alignment;
  final double stiffness;
  final double damping;

  @override
  State<SpringScale> createState() => _SpringScaleState();
}

class _SpringScaleState extends State<SpringScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: widget.scale,
  );

  @override
  void didUpdateWidget(SpringScale old) {
    super.didUpdateWidget(old);
    if (old.scale == widget.scale) return;
    if (reduceMotion(context)) {
      _c.stop();
      _c.value = widget.scale;
      return;
    }
    _c.animateWith(
      SpringSimulation(
        iosSpring(stiffness: widget.stiffness, ratio: widget.damping),
        _c.value,
        widget.scale,
        _c.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) => Transform.scale(
        scale: _c.value,
        alignment: widget.alignment,
        child: child,
      ),
    );
  }
}

/// A soft glass circle that flashes in behind a glyph while it is pressed and
/// fades out slowly after, like the highlight iOS 26 draws under transport
/// controls. Plain gradients, no backdrop filter: it is cheap.
class PressFlash extends StatelessWidget {
  const PressFlash({
    super.key,
    required this.down,
    required this.size,
    required this.child,
  });

  final bool down;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotion(context);
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: down ? 1 : 0,
            duration: reduce
                ? Duration.zero
                : Duration(milliseconds: down ? 70 : 420),
            curve: Curves.easeOut,
            child: SizedBox(
              width: size,
              height: size,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Colors.white.withValues(alpha: 0.30),
                      Colors.white.withValues(alpha: 0.16),
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.30),
                    width: 0.75,
                  ),
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Single-line text that scrolls slowly sideways when it does not fit, like
/// Apple Music's long titles: it rests, glides to the end, rests, then eases
/// back. Fits -> a plain ellipsis-free [Text]. Stops with reduced motion and
/// while the screen is not visible (TickerMode).
class AppleMarquee extends StatelessWidget {
  const AppleMarquee({super.key, required this.text, required this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final effective = DefaultTextStyle.of(context).style.merge(style);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: effective),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final overflow = painter.width - constraints.maxWidth;
        final height = painter.height;
        painter.dispose();
        if (!constraints.hasBoundedWidth || overflow <= 0.5) {
          return Text(text, maxLines: 1, style: style);
        }
        if (!ambientMotionEnabled(context)) {
          return Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
        }
        return _Scroller(
          text: text,
          style: style,
          overflow: overflow + 12,
          height: height,
        );
      },
    );
  }
}

class _Scroller extends StatefulWidget {
  const _Scroller({
    required this.text,
    required this.style,
    required this.overflow,
    required this.height,
  });

  final String text;
  final TextStyle? style;
  final double overflow;
  final double height;

  @override
  State<_Scroller> createState() => _ScrollerState();
}

class _ScrollerState extends State<_Scroller>
    with SingleTickerProviderStateMixin {
  static const double _pxPerSecond = 28;
  static const double _holdStart = 2.2;
  static const double _holdEnd = 1.2;
  static const double _back = 0.45;

  late final AnimationController _c = AnimationController(vsync: this);
  bool? _reduce;

  double get _scrollSeconds => widget.overflow / _pxPerSecond;
  double get _total => _holdStart + _scrollSeconds + _holdEnd + _back;

  void _sync() {
    _c.duration = Duration(milliseconds: (_total * 1000).round());
    if (_reduce == true) {
      _c.stop();
      _c.value = 0;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = reduceMotion(context);
    if (reduce != _reduce) {
      _reduce = reduce;
      _sync();
    }
  }

  @override
  void didUpdateWidget(_Scroller old) {
    super.didUpdateWidget(old);
    if (old.overflow != widget.overflow) _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// 0..1 scroll fraction at controller time [v].
  double _fraction(double v) {
    final s = v * _total;
    if (s < _holdStart) return 0;
    if (s < _holdStart + _scrollSeconds) {
      return (s - _holdStart) / _scrollSeconds;
    }
    if (s < _holdStart + _scrollSeconds + _holdEnd) return 1;
    final b = (s - _holdStart - _scrollSeconds - _holdEnd) / _back;
    return 1 - Curves.easeInOut.transform(b.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final animating = _reduce != true;
    return Semantics(
      label: widget.text,
      excludeSemantics: true,
      child: SizedBox(
        height: widget.height,
        child: ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => LinearGradient(
              colors: const [
                Color(0x00FFFFFF),
                Color(0xFFFFFFFF),
                Color(0xFFFFFFFF),
                Color(0x00FFFFFF),
              ],
              stops: [
                0,
                animating ? 0.04 : 0,
                0.94,
                1,
              ].map((e) => e.toDouble()).toList(),
            ).createShader(r),
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, child) => Transform.translate(
                offset: Offset(
                  -widget.overflow * _fraction(math.min(_c.value, 1)),
                  0,
                ),
                child: child,
              ),
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 0,
                maxWidth: double.infinity,
                child: Text(
                  widget.text,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: widget.style,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Slides and cross-fades between two versions of [child] when [contentKey]
/// changes, in the direction of travel: [direction] 1 brings the new content
/// in from the right (next song), -1 from the left (previous). Does nothing
/// special (the child just swaps) when [animate] is false or animations are
/// reduced. Used for the Now Playing artwork.
class DirectionalSwitcher extends StatefulWidget {
  const DirectionalSwitcher({
    super.key,
    required this.contentKey,
    required this.direction,
    required this.animate,
    required this.child,
  });

  final Object? contentKey;
  final int direction;
  final bool animate;
  final Widget child;

  @override
  State<DirectionalSwitcher> createState() => _DirectionalSwitcherState();
}

class _DirectionalSwitcherState extends State<DirectionalSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    value: 1,
  )..addStatusListener(_onStatus);

  Widget? _outgoing;
  int _dir = 1;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoing != null) {
      setState(() => _outgoing = null);
    }
  }

  @override
  void didUpdateWidget(DirectionalSwitcher old) {
    super.didUpdateWidget(old);
    if (old.contentKey == widget.contentKey) return;
    if (!widget.animate || reduceMotion(context)) {
      _outgoing = null;
      _c.value = 1;
      return;
    }
    _outgoing = old.child;
    _dir = widget.direction >= 0 ? 1 : -1;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outgoing = _outgoing;
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 300.0;
        return AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = Curves.easeOutCubic.transform(_c.value);
            return Stack(
              clipBehavior: Clip.none,
              fit: StackFit.passthrough,
              children: [
                if (outgoing == null)
                  const SizedBox.shrink()
                else
                  Positioned.fill(
                    child: IgnorePointer(
                      child: HeroMode(
                        enabled: false,
                        child: Opacity(
                          opacity: (1 - t * 1.4).clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(-_dir * w * 0.55 * t, 0),
                            child: outgoing,
                          ),
                        ),
                      ),
                    ),
                  ),
                Opacity(
                  opacity: outgoing == null ? 1 : t.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(_dir * w * 0.55 * (1 - t), 0),
                    child: widget.child,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
