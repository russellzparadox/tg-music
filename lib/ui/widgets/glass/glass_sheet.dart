import 'package:flutter/material.dart';

import '../../theme/apple_style.dart';
import 'liquid_glass.dart';

/// Liquid Glass bottom-sheet surface for library sheets in the Apple style
/// (theme-adaptive; the player's dark variant is `AppleGlassSheet`). Pair it
/// with `backgroundColor: Colors.transparent` and `showDragHandle: false`
/// on the route: the grabber is drawn here, inside the glass.
class GlassSheetSurface extends StatelessWidget {
  const GlassSheetSurface({super.key, required this.child});

  final Widget child;

  /// Route arguments for `showModalBottomSheet` that go with [GlassSheetSurface].
  static Color? backgroundFor(BuildContext context) =>
      context.isApple ? Colors.transparent : null;

  @override
  Widget build(BuildContext context) {
    final t = context.apple;
    if (t == null) return child;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: LiquidGlass(
        radius: BorderRadius.circular(28),
        blur: 32,
        tint: t.elevated.withValues(alpha: t.isDark ? 0.35 : 0.45),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: t.tertiaryLabel,
                borderRadius: const BorderRadius.all(Radius.circular(3)),
              ),
              child: const SizedBox(width: 36, height: 5),
            ),
            const SizedBox(height: 4),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}
