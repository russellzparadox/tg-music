import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';
import 'expressive_loader.dart';
import 'player/motion.dart';

/// Filled play/pause button whose container morphs circle <-> cookie and whose
/// icon morphs between play and pause. Squashes slightly while pressed.
/// While [loading], the container becomes a morphing loader and the glyph stays.
///
/// In the Apple Music style it is just the play/pause glyph (no container) in
/// [color], shrinking a little while pressed; loading shows the loader in its
/// place.
class ExpressivePlayButton extends StatefulWidget {
  const ExpressivePlayButton({
    super.key,
    required this.playing,
    required this.onPressed,
    this.size = 88,
    this.loading = false,
    this.color,
  });

  final bool playing;
  final VoidCallback onPressed;
  final double size;
  final bool loading;

  /// Glyph colour in the Apple style (default: the Apple label colour).
  final Color? color;

  @override
  State<ExpressivePlayButton> createState() => _ExpressivePlayButtonState();
}

class _ExpressivePlayButtonState extends State<ExpressivePlayButton>
    with TickerProviderStateMixin {
  static final _morph = Morph(
    MaterialShapes.circle,
    MaterialShapes.cookie9Sided,
  );

  late final AnimationController _shape = AnimationController(
    vsync: this,
    duration: ExpressiveMotion.effectsSlow.duration,
    value: widget.playing ? 1 : 0,
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: ExpressiveMotion.spatialFast.duration,
  );

  /// Apple style: the glyph pops (shrinks, then springs back with a little
  /// overshoot) every time play / pause flips.
  late final AnimationController _pop = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );
  bool _down = false;

  void _setDown(bool v) {
    if (_down == v) return;
    setState(() => _down = v);
    v ? _press.forward() : _press.reverse();
  }

  late final Animation<double> _shapeT = CurvedAnimation(
    parent: _shape,
    curve: ExpressiveMotion.effectsSlow,
  );
  late final Animation<double> _scale = Tween<double>(begin: 1, end: 0.9)
      .animate(
        CurvedAnimation(parent: _press, curve: ExpressiveMotion.spatialFast),
      );

  @override
  void didUpdateWidget(ExpressivePlayButton old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) {
      if (reduceMotion(context)) {
        _shape.value = widget.playing ? 1 : 0;
      } else {
        widget.playing ? _shape.forward() : _shape.reverse();
        if (context.isApple) {
          _pop.value = 0.8;
          _pop.animateWith(
            SpringSimulation(iosSpring(stiffness: 380, ratio: 0.5), 0.8, 1, 0),
          );
        }
      }
    }
  }

  @override
  void dispose() {
    _shape.dispose();
    _press.dispose();
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final apple = context.apple;
    final glyph = apple == null ? null : widget.color ?? apple.label;
    return Semantics(
      button: true,
      label: widget.loading
          ? 'Loading, ${widget.playing ? 'pause' : 'play'}'
          : (widget.playing ? 'Pause' : 'Play'),
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _setDown(true),
        onPointerUp: (_) => _setDown(false),
        onPointerCancel: (_) => _setDown(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: ScaleTransition(
            scale: _scale,
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (glyph != null) ...[
                    if (widget.loading)
                      ExpressiveLoader(size: widget.size * 0.6, color: glyph)
                    else
                      PressFlash(
                        down: _down,
                        size: widget.size * 0.95,
                        child: AnimatedBuilder(
                          animation: _pop,
                          builder: (context, child) =>
                              Transform.scale(scale: _pop.value, child: child),
                          child: AnimatedIcon(
                            icon: AnimatedIcons.play_pause,
                            progress: _shape,
                            size: widget.size * 0.62,
                            color: glyph,
                          ),
                        ),
                      ),
                  ] else ...[
                    if (widget.loading)
                      ExpressiveLoader(size: widget.size, color: scheme.primary)
                    else
                      ClipPath(
                        clipper: MorphClipper(_morph, _shapeT),
                        child: ColoredBox(
                          color: scheme.primary,
                          child: SizedBox(
                            width: widget.size,
                            height: widget.size,
                          ),
                        ),
                      ),
                    AnimatedIcon(
                      icon: AnimatedIcons.play_pause,
                      progress: _shape, // 0 = play, 1 = pause; same controller as the morph
                      size: widget.size * 0.45,
                      color: scheme.onPrimary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
