import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../../state/analysis_providers.dart';
import '../../../state/ui_providers.dart';
import '../../theme/apple_style.dart';
import '../../theme/cover_palette.dart';
import '../../theme/expressive_motion.dart';
import 'beat_animation_setting.dart';
import 'beat_clock.dart';
import 'on_art.dart';

/// Rebuilds only its own subtree on each beat frame, inside a RepaintBoundary.
class BeatBuilder extends StatelessWidget {
  const BeatBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, BeatFrame frame) builder;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ValueListenableBuilder<BeatFrame>(
      valueListenable: BeatClock.of(context),
      builder: (context, frame, _) => builder(context, frame),
    ),
  );
}

/// Apple style artwork: it scales subtly on each beat (1.0 to 1.018) over a
/// soft glow in the cover's colour that brightens with the pulse. Layout is
/// the child's; the glow sits outside it and paints nothing else.
class BeatArtwork extends ConsumerWidget {
  const BeatArtwork({super.key, required this.coverPath, required this.child});

  final String? coverPath;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!BeatClock.isActive(context)) return child;
    final path = coverPath;
    final usable = path != null && path.isNotEmpty && File(path).existsSync();
    final glow = usable
        ? ref
              .watch(
                coverSchemeProvider((path: path, brightness: Brightness.dark)),
              )
              .value
              ?.primary
        : null;
    final color = glow ?? Colors.white;
    final radius = BorderRadius.circular(AppleTokens.largeArtRadius);
    final listenable = BeatClock.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: ValueListenableBuilder<BeatFrame>(
                valueListenable: listenable,
                builder: (context, f, _) => DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.10 + 0.45 * f.pulse),
                        blurRadius: 60 + 20 * f.pulse,
                        spreadRadius: 4 + 6 * f.pulse,
                      ),
                    ],
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
        ValueListenableBuilder<BeatFrame>(
          valueListenable: listenable,
          child: RepaintBoundary(child: child),
          builder: (context, f, child) =>
              Transform.scale(scale: 1 + 0.018 * f.pulse, child: child),
        ),
      ],
    );
  }
}

/// [child] wrapped in the Apple artwork beat effect when [active] (the
/// effect's setting, see [beatEffectOnProvider]); the bare child otherwise.
Widget beatArtworkIfActive({
  required bool active,
  required String? coverPath,
  required Widget child,
}) => active ? BeatArtwork(coverPath: coverPath, child: child) : child;

/// Paints behind [child] in a square of side [extent], centred on it. The
/// square may be larger than the child; it does not change the child's layout.
class BeatBehind extends StatelessWidget {
  const BeatBehind({
    super.key,
    required this.extent,
    required this.painter,
    required this.child,
  });

  final double extent;
  final CustomPainter Function(BuildContext context, BeatFrame frame) painter;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!BeatClock.isActive(context)) return child;
    final listenable = BeatClock.of(context);
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: OverflowBox(
              minWidth: extent,
              maxWidth: extent,
              minHeight: extent,
              maxHeight: extent,
              child: RepaintBoundary(
                child: ValueListenableBuilder<BeatFrame>(
                  valueListenable: listenable,
                  builder: (context, frame, _) => CustomPaint(
                    size: Size.square(extent),
                    painter: painter(context, frame),
                  ),
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Material: a morphing expressive shape behind the play button. It turns
/// slowly and swells with the beat.
class BeatHalo extends StatelessWidget {
  const BeatHalo({super.key, required this.size, required this.child});

  /// Side of the play button the halo sits behind.
  final double size;
  final Widget child;

  static final Morph _morph = Morph(
    MaterialShapes.sunny,
    MaterialShapes.cookie9Sided,
  );

  @override
  Widget build(BuildContext context) => BeatBehind(
    extent: size * 1.32,
    painter: (context, frame) => _HaloPainter(
      frame: frame,
      color: Theme.of(context).colorScheme.primary,
      morph: _morph,
    ),
    child: child,
  );
}

class _HaloPainter extends CustomPainter {
  _HaloPainter({required this.frame, required this.color, required this.morph});

  final BeatFrame frame;
  final Color color;
  final Morph morph;

  @override
  void paint(Canvas canvas, Size size) {
    // Two shape morphs per turn; one turn per haloTurnMs.
    final progress = 0.5 + 0.5 * math.sin(2 * math.pi * frame.turns * 2);
    final scale = 0.9 + 0.12 * frame.pulse;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(2 * math.pi * frame.turns);
    canvas.scale(size.width * scale, size.height * scale);
    canvas.translate(-0.5, -0.5);
    canvas.drawPath(
      morph.toPath(progress: progress),
      Paint()..color = color.withValues(alpha: 0.2 + 0.12 * frame.pulse),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HaloPainter old) =>
      old.frame.pulse != frame.pulse ||
      old.frame.turns != frame.turns ||
      old.color != color;
}

/// One UI: two soft concentric rings behind the play circle. They start at
/// the circle's edge on each beat, expand and fade.
class BeatRings extends StatelessWidget {
  const BeatRings({super.key, required this.diameter, required this.child});

  /// Diameter of the play circle the rings sit behind.
  final double diameter;
  final Widget child;

  @override
  Widget build(BuildContext context) => BeatBehind(
    extent: diameter + 84,
    painter: (context, frame) =>
        _RingsPainter(frame: frame, radius: diameter / 2, color: OnArt.primary),
    child: child,
  );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter({
    required this.frame,
    required this.radius,
    required this.color,
  });

  final BeatFrame frame;
  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // `e` runs 0 at the beat to 1 as the pulse decays; the rings grow with it
    // and are invisible at rest (pulse 0).
    final e = 1 - frame.pulse.clamp(0.0, 1.0);
    final c = size.center(Offset.zero);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(
      c,
      radius + 20 * e,
      stroke..color = color.withValues(alpha: 0.34 * frame.pulse),
    );
    canvas.drawCircle(
      c,
      radius + 38 * e,
      stroke..color = color.withValues(alpha: 0.18 * frame.pulse),
    );
  }

  @override
  bool shouldRepaint(_RingsPainter old) =>
      old.frame.pulse != frame.pulse ||
      old.radius != radius ||
      old.color != color;
}

/// Lyrics: a subtle brightness pulse over the page background.
class BeatBackdrop extends StatelessWidget {
  const BeatBackdrop({super.key, required this.color, required this.child});

  /// Colour washed over the page at full pulse (low opacity).
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!BeatClock.isActive(context)) return child;
    return Stack(
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: BeatBuilder(
              builder: (context, f) =>
                  ColoredBox(color: color.withValues(alpha: 0.05 * f.pulse)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Runs the beat clock for whatever the player is playing, for screens that
/// are not the Now Playing page (the lyrics).
class BeatFromPlayer extends ConsumerWidget {
  const BeatFromPlayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(beatEffectOnProvider);
    final state = ref.watch(playerStateProvider);
    final id = state.current?.id;
    final analysis = active && id != null
        ? ref.watch(beatAnalysisProvider(id)).value
        : null;
    return BeatClock(
      positionMs: state.position.inMilliseconds,
      playing: state.playing && !state.buffering,
      analysis: analysis,
      active: active,
      reduceMotion: reduceMotion(context),
      child: child,
    );
  }
}
