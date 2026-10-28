import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/oneui_style.dart';
import '../theme/expressive_shapes.dart';

/// Expressive loading indicator: a filled shape that keeps morphing through a
/// sequence of Material shapes while rotating. Replaces
/// CircularProgressIndicator for indeterminate waits.
class ExpressiveLoader extends StatefulWidget {
  const ExpressiveLoader({super.key, this.size = 48, this.color});
  final double size;
  final Color? color;

  @override
  State<ExpressiveLoader> createState() => _ExpressiveLoaderState();
}

class _ExpressiveLoaderState extends State<ExpressiveLoader>
    with SingleTickerProviderStateMixin {
  static final _shapes = [
    MaterialShapes.softBurst,
    MaterialShapes.cookie9Sided,
    MaterialShapes.pentagon,
    MaterialShapes.pill,
    MaterialShapes.sunny,
    MaterialShapes.cookie4Sided,
    MaterialShapes.oval,
  ];
  static final _morphs = [
    for (var i = 0; i < _shapes.length; i++)
      Morph(_shapes[i], _shapes[(i + 1) % _shapes.length]),
  ];
  static const _stepMs = 650;

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _stepMs * _morphs.length),
  )..repeat();

  bool? _reduce;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = reduceMotion(context);
    if (r != _reduce) {
      _reduce = r;
      if (r) {
        _c.stop();
      } else {
        _c.repeat();
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (context.isApple) {
      // Apple style: the iOS activity spinner at the same footprint.
      return Semantics(
        label: 'Loading',
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: Center(
            child: CupertinoActivityIndicator(
              radius: (widget.size * 0.25).clamp(7.0, 16.0),
              animating: _reduce != true,
              color: widget.color,
            ),
          ),
        ),
      );
    }
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    if (context.isOneUi) {
      // One UI uses a plain circular indicator, not the morphing shape.
      return Semantics(
        label: 'Loading',
        child: SizedBox.square(
          dimension: widget.size,
          child: Center(
            child: SizedBox.square(
              dimension: widget.size * 0.6,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: widget.color ?? context.oneUi!.accent,
              ),
            ),
          ),
        ),
      );
    }
    if (_reduce == true) {
      // Remove animations: a static soft burst, same size and semantics.
      return Semantics(
        label: 'Loading',
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: ClipPath(
            clipper: PolygonClipper(MaterialShapes.softBurst),
            child: ColoredBox(color: color),
          ),
        ),
      );
    }
    return Semantics(
      label: 'Loading',
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final pos = _c.value * _morphs.length;
            final i = pos.floor().clamp(0, _morphs.length - 1);
            final t = Curves.easeInOutCubic.transform(pos - i);
            return Transform.rotate(
              angle: _c.value * 2 * math.pi * 2,
              child: ClipPath(
                clipper: MorphClipper(_morphs[i], AlwaysStoppedAnimation(t)),
                child: ColoredBox(color: color),
              ),
            );
          },
        ),
      ),
    );
  }
}
