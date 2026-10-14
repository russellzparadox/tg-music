import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/expressive_shapes.dart';

/// The TG Music badge: a soft-burst container with a note. Decorative.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 144});
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: ClipPath(
          clipper: PolygonClipper(MaterialShapes.softBurst),
          child: ColoredBox(
            color: scheme.primaryContainer,
            child: Icon(
              Icons.music_note_rounded,
              size: size * 0.44,
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
      ),
    );
  }
}
