import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';

/// Filled play/pause button whose container morphs circle <-> cookie and whose
/// icon cross-fades. Squashes slightly while pressed.
class ExpressivePlayButton extends StatefulWidget {
  const ExpressivePlayButton({
    super.key,
    required this.playing,
    required this.onPressed,
    this.size = 88,
  });

  final bool playing;
  final VoidCallback onPressed;
  final double size;

  @override
  State<ExpressivePlayButton> createState() => _ExpressivePlayButtonState();
}

class _ExpressivePlayButtonState extends State<ExpressivePlayButton>
    with TickerProviderStateMixin {
  static final _morph =
      Morph(MaterialShapes.circle, MaterialShapes.cookie9Sided);

  late final AnimationController _shape = AnimationController(
    vsync: this,
    duration: ExpressiveMotion.effectsSlow.duration,
    value: widget.playing ? 1 : 0,
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: ExpressiveMotion.spatialFast.duration,
  );

  late final Animation<double> _shapeT =
      CurvedAnimation(parent: _shape, curve: ExpressiveMotion.effectsSlow);
  late final Animation<double> _scale = Tween<double>(begin: 1, end: 0.9)
      .animate(CurvedAnimation(
          parent: _press, curve: ExpressiveMotion.spatialFast));

  @override
  void didUpdateWidget(ExpressivePlayButton old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) {
      widget.playing ? _shape.forward() : _shape.reverse();
    }
  }

  @override
  void dispose() {
    _shape.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: widget.playing ? 'Pause' : 'Play',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press.forward(),
        onTapUp: (_) => _press.reverse(),
        onTapCancel: () => _press.reverse(),
        onTap: widget.onPressed,
        child: ScaleTransition(
          scale: _scale,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: ClipPath(
              clipper: MorphClipper(_morph, _shapeT),
              child: ColoredBox(
                color: scheme.primary,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Icon(
                      widget.playing ? Icons.pause : Icons.play_arrow,
                      key: ValueKey(widget.playing),
                      size: widget.size * 0.45,
                      color: scheme.onPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
