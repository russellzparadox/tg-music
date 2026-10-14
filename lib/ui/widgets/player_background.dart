import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';

/// Backdrop behind Now Playing. Stub: paints today's gradient (primary
/// container fading into the surface). The appearance package replaces it with
/// the Default / Gradient / Blur styles.
class PlayerBackground extends ConsumerWidget {
  const PlayerBackground({super.key, required this.track, required this.child});

  final Track track;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                scheme.primaryContainer.withValues(alpha: 0.55),
                scheme.surface,
              ],
            ),
          ),
          child: const SizedBox.expand(),
        ),
        child,
      ],
    );
  }
}
