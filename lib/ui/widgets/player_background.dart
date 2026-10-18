import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/appearance_providers.dart';
import '../theme/apple_style.dart';
import '../theme/cover_palette.dart';

/// Backdrop behind the whole Now Playing screen (app bar included), in the
/// style picked in Settings > Player background:
/// - Default: a soft tint from the app theme (the original look).
/// - Gradient: colors extracted from the album cover.
/// - Blur: the album cover, blurred and dimmed under a surface scrim. This is
///   the one opt-in exception to DESIGN.md's "no glass blur" rule.
/// Any style without a usable cover falls back to Default.
///
/// The Apple Music style ignores that setting: it always shows the cover
/// heavily blurred, darkened and slowly drifting, so a white foreground works.
class PlayerBackground extends ConsumerWidget {
  const PlayerBackground({super.key, required this.track, required this.child});

  final Track track;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(playerBackgroundProvider);
    final scheme = Theme.of(context).colorScheme;
    final path = track.coverPath;
    final hasCover = path != null && path.isNotEmpty;

    Widget layer = const _StandardLayer(key: ValueKey('standard'));
    if (context.isApple) {
      // A cheap stat keeps a deleted cover from leaving an empty scrim.
      final usable = hasCover && File(path).existsSync();
      layer = _AppleLayer(
        key: ValueKey(('apple', usable ? path : null)),
        path: usable ? path : null,
      );
    } else {
      switch (style) {
        case PlayerBackgroundStyle.standard:
          break;
        case PlayerBackgroundStyle.gradient:
          if (hasCover) {
            final cover = ref
                .watch(
                  coverSchemeProvider((
                    path: path,
                    brightness: scheme.brightness,
                  )),
                )
                .value;
            if (cover != null) {
              layer = _GradientLayer(
                key: ValueKey(('gradient', cover.primaryContainer)),
                tint: cover.primaryContainer,
              );
            }
          }
        case PlayerBackgroundStyle.blur:
          // A cheap stat keeps a deleted cover from leaving an empty scrim.
          if (hasCover && File(path).existsSync()) {
            layer = _BlurLayer(key: ValueKey(('blur', path)), path: path);
          }
      }
    }

    final animate = !MediaQuery.disableAnimationsOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // The position ticks and controls above must not repaint the
        // backdrop (the blur is the expensive part).
        RepaintBoundary(
          child: AnimatedSwitcher(
            duration: animate
                ? const Duration(milliseconds: 400)
                : Duration.zero,
            layoutBuilder: (current, previous) =>
                Stack(fit: StackFit.expand, children: [...previous, ?current]),
            child: layer,
          ),
        ),
        child,
      ],
    );
  }
}

/// Today's tint: primary container fading into the surface.
class _StandardLayer extends StatelessWidget {
  const _StandardLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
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
    );
  }
}

/// Cover colors at the top, settling into the app surface where the controls
/// sit, so the theme-role controls keep their contrast.
class _GradientLayer extends StatelessWidget {
  const _GradientLayer({super.key, required this.tint});

  final Color tint;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tint, Color.lerp(tint, surface, 0.6)!, surface],
          stops: const [0, 0.55, 1],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// Blurred cover under a surface scrim ([kBlurScrimAlpha]) that turns into
/// solid surface over the bottom 35 % so the control area stays calm.
class _BlurLayer extends StatelessWidget {
  const _BlurLayer({super.key, required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: 40,
              sigmaY: 40,
              tileMode: TileMode.clamp,
            ),
            // Scaled up so the blur's soft edges fall outside the screen.
            child: Transform.scale(
              scale: 1.4,
              child: Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: 200,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => ColoredBox(color: surface),
              ),
            ),
          ),
          ColoredBox(color: surface.withValues(alpha: kBlurScrimAlpha)),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [surface.withValues(alpha: 0), surface],
                stops: const [0.65, 1],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Apple Music's player backdrop: the cover blown up, blurred hard and darkened
/// so white controls stay legible, drifting slowly. Without a cover it is a
/// dark grey fade. Always dark, whatever the app brightness.
class _AppleLayer extends StatefulWidget {
  const _AppleLayer({super.key, required this.path});

  final String? path;

  @override
  State<_AppleLayer> createState() => _AppleLayerState();
}

class _AppleLayerState extends State<_AppleLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 36),
  );
  bool? _reduce;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce == _reduce) return;
    _reduce = reduce;
    // Only a cover drifts; the plain fallback stays still.
    if (reduce || widget.path == null) {
      _drift.stop();
    } else {
      _drift.repeat();
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppleTokens.dark;
    final path = widget.path;
    if (path == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [dark.elevated, dark.background],
          ),
        ),
        child: const SizedBox.expand(),
      );
    }
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: dark.background),
          ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: 60,
              sigmaY: 60,
              tileMode: TileMode.clamp,
            ),
            child: AnimatedBuilder(
              animation: _drift,
              // Scaled up so the blur's soft edges and the drift stay off
              // screen.
              child: Transform.scale(
                scale: 2,
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: 200,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => ColoredBox(color: dark.elevated),
                ),
              ),
              builder: (context, child) {
                final t = _drift.value * 2 * math.pi;
                return Transform.rotate(
                  angle: math.sin(t) * 0.12,
                  child: Transform.translate(
                    offset: Offset(math.sin(t) * 24, math.cos(t) * 24),
                    child: child,
                  ),
                );
              },
            ),
          ),
          // Darkened so the white foreground keeps its contrast on any cover.
          ColoredBox(color: dark.background.withValues(alpha: 0.5)),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  dark.background.withValues(alpha: 0),
                  dark.background.withValues(alpha: 0.35),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
