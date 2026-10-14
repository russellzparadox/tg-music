import 'package:flutter/material.dart';

import 'expressive_motion.dart';

/// Route that rises from the bottom on a spring while its top corners round
/// off, for opening Now Playing from the mini player.
class ExpressiveRoute<T> extends PageRoute<T> {
  ExpressiveRoute({required this.builder});
  final WidgetBuilder builder;

  @override
  Duration get transitionDuration => ExpressiveMotion.spatialDefault.duration;
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 260);
  @override
  bool get opaque => true;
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
    Animation<double> a,
    Animation<double> b,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion(context)) {
      return FadeTransition(opacity: animation, child: child);
    }
    final curved = CurvedAnimation(
      parent: animation,
      curve: ExpressiveMotion.spatialDefault,
      reverseCurve: Curves.easeInCubic,
    );
    return AnimatedBuilder(
      animation: curved,
      builder: (context, _) {
        final v = curved.value;
        return FractionalTranslation(
          translation: Offset(0, 1 - v),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(32 * (1 - v.clamp(0.0, 1.0))),
            ),
            child: FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: const Interval(0, 0.4),
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
