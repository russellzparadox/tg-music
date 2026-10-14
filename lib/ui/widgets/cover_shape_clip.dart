import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../state/cover_shape_provider.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';

/// Clips [child] to the "Cover shape" setting. When the setting changes, the
/// old shape morphs into the new one (skipped with reduce motion).
///
/// Give the child no clip of its own (e.g. `CoverArt(radius: 0)`), so this is
/// the only shape applied to the cover.
class CoverShapeClip extends ConsumerStatefulWidget {
  const CoverShapeClip({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CoverShapeClip> createState() => _CoverShapeClipState();
}

class _CoverShapeClipState extends ConsumerState<CoverShapeClip>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 450);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
    value: 1,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: ExpressiveMotion.spatialDefault,
  );

  late CoverShape _shape = ref.read(coverShapeProvider);
  late Morph _morph = Morph(_shape.polygon, _shape.polygon);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _morphTo(CoverShape next) {
    if (next == _shape) return;
    final from = _shape;
    setState(() {
      _shape = next;
      _morph = Morph(from.polygon, next.polygon);
    });
    if (reduceMotion(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<CoverShape>(coverShapeProvider, (_, next) => _morphTo(next));
    return ClipPath(
      clipper: MorphClipper(_morph, _progress),
      child: widget.child,
    );
  }
}
