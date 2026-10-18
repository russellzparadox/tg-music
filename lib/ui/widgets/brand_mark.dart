import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';

/// The TG Music badge: a soft-burst container with a note. Decorative.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 144});
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final apple = context.apple;
    if (apple != null) {
      // Apple style: an app-icon squircle with a white note on the accent.
      return ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * 0.225),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [apple.accent.withValues(alpha: 0.85), apple.accent],
            ),
          ),
          child: Icon(
            Icons.music_note_rounded,
            size: size * 0.55,
            color: Colors.white,
          ),
        ),
      );
    }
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
