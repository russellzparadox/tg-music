import 'package:flutter/material.dart';

import '../../util/format.dart';

/// A whole number that counts up to [value] when it first shows. Static when
/// [animate] is false (share image) or the system disables animations.
class CountUp extends StatelessWidget {
  const CountUp({
    super.key,
    required this.value,
    this.style,
    this.format = _plain,
    this.animate = true,
    this.duration = const Duration(milliseconds: 1200),
  });

  final int value;
  final TextStyle? style;
  final String Function(int value) format;
  final bool animate;
  final Duration duration;

  static String _plain(int n) => '$n';

  @override
  Widget build(BuildContext context) {
    Widget text(int n) => Semantics(
      label: format(value),
      excludeSemantics: true,
      child: Text(
        format(n),
        style: style?.copyWith(fontFeatures: tabularFigures),
      ),
    );

    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      return text(value);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => text(v.round()),
    );
  }
}
