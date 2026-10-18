import 'package:flutter/material.dart';

import '../../theme/expressive_motion.dart' show reduceMotion;
import 'glass_motion.dart';

/// Container-transform style route: the page opens as a window that grows
/// from [origin] (the mini player pill, in global coordinates) to the full
/// screen on a spring, its corners rounding off, while the shared cover Hero
/// flies up. Closing shrinks it back to the pill. The page is laid out at its
/// final size the whole time (it is revealed, not squashed), so it never
/// reflows mid-flight. [origin] is read when the route is pushed and again on
/// pop, so a pill that has moved is still found.
class ExpandFromRectRoute<T> extends PageRoute<T> {
  ExpandFromRectRoute({
    required this.builder,
    required this.origin,
    this.originRadius = 20,
    super.settings,
  });

  final WidgetBuilder builder;

  /// Current global rect of the widget the page grows from.
  final Rect? Function() origin;
  final double originRadius;

  @override
  bool get opaque => false;
  @override
  Duration get transitionDuration => AppleMotion.curve.duration;
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 340);
  @override
  bool get barrierDismissible => false;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final from = origin();
    if (reduceMotion(context) || from == null) {
      return FadeTransition(opacity: animation, child: child);
    }
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppleMotion.curve,
      reverseCurve: Curves.easeInOutCubic,
    );
    final fade = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 0.45, curve: Curves.easeOut),
      reverseCurve: const Interval(0.55, 1, curve: Curves.easeIn),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final full = Offset.zero & box.biggest;
        return AnimatedBuilder(
          animation: curved,
          child: FadeTransition(opacity: fade, child: child),
          builder: (context, child) {
            final v = curved.value;
            // Overshoot of the spring may grow past the screen: keep inside.
            final rect = Rect.lerp(origin() ?? from, full, v)!.intersect(full);
            final radius = (originRadius * (1 - v)).clamp(0.0, originRadius);
            return Stack(
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: OverflowBox(
                      alignment: Alignment.topCenter,
                      minWidth: full.width,
                      maxWidth: full.width,
                      minHeight: full.height,
                      maxHeight: full.height,
                      child: child,
                    ),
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
