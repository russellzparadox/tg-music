import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/appearance_providers.dart';
import '../theme/accent.dart';
import '../theme/apple_style.dart';
import '../theme/cover_palette.dart';
import '../theme/oneui_style.dart';
import '../theme/system_bars.dart';
import 'glass/effects_scope.dart';
import 'player/motion.dart';

/// Backdrop behind the whole Now Playing screen (app bar included), in the
/// style picked in Settings > Player background:
/// - Default: a soft tint from the app theme (the original look).
/// - Gradient: colors extracted from the album cover.
/// - Blur: the album cover, blurred and dimmed under a surface scrim. This is
///   the one opt-in exception to DESIGN.md's "no glass blur" rule.
/// - Solid: one flat dark colour from the cover, no blur and no motion. It
///   applies in every style, and its foreground is white.
/// Any style without a usable cover falls back to Default.
///
/// The Apple Music style ignores the other settings: it always shows the cover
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
    // Solid is one flat colour in every style, so it is checked first.
    final solid = style == PlayerBackgroundStyle.solid
        ? solidBackgroundFor(
            hasCover && File(path).existsSync()
                ? ref
                      .watch(
                        coverSchemeProvider((
                          path: path,
                          brightness: Brightness.dark,
                        )),
                      )
                      .value
                : null,
          )
        : null;
    if (solid != null) {
      layer = _SolidLayer(key: ValueKey(('solid', solid)), color: solid);
    } else if (context.isApple) {
      // A cheap stat keeps a deleted cover from leaving an empty scrim.
      final usable = hasCover && File(path).existsSync();
      final cover = usable
          ? ref
                .watch(
                  coverSchemeProvider((
                    path: path,
                    brightness: Brightness.dark,
                  )),
                )
                .value
          : null;
      // One layer for the whole session: a new song's colours cross-fade
      // inside it instead of swapping widgets.
      layer = _AppleLayer(
        key: const ValueKey('apple'),
        animated: usable,
        palette: usable ? applePalette(cover) : null,
      );
    } else if (context.isOneUi) {
      // One UI: the cover colour softened into black, static (no blur, no
      // blobs), so the white foreground keeps its contrast.
      final usable = hasCover && File(path).existsSync();
      final cover = usable
          ? ref
                .watch(
                  coverSchemeProvider((
                    path: path,
                    brightness: Brightness.dark,
                  )),
                )
                .value
          : null;
      layer = _OneUiLayer(
        key: ValueKey(('oneui', cover?.primaryContainer)),
        tint: cover?.primaryContainer,
      );
    } else {
      switch (style) {
        case PlayerBackgroundStyle.standard:
          break;
        case PlayerBackgroundStyle.solid:
          break; // Drawn above, in every style.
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
            layer = !context.heavyEffects
                // No image blur: keep the cover's own colour as a soft tint.
                ? _gradientFor(ref, path, scheme) ?? layer
                : _BlurLayer(key: ValueKey(('blur', path)), path: path);
          }
      }
    }

    final animate = !MediaQuery.disableAnimationsOf(context);
    // The Material solid background is dark in either app brightness, so its
    // ink is white too (the Apple and One UI players already are).
    final whiteInk = solid != null && !context.isApple && !context.isOneUi;
    // The Apple style player is dark art in light mode too: light bar icons.
    return SystemBars(
      // Apple, One UI and solid players are dark whatever the app brightness.
      onDark: solid != null || context.isApple || context.isOneUi ? true : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The position ticks and controls above must not repaint the
          // backdrop (the blur is the expensive part).
          RepaintBoundary(
            child: AnimatedSwitcher(
              duration: animate
                  ? const Duration(milliseconds: 400)
                  : Duration.zero,
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: layer,
            ),
          ),
          whiteInk
              ? Theme(data: _whiteInkTheme(Theme.of(context)), child: child)
              : child,
        ],
      ),
    );
  }
}

/// Flat fill for the solid style: the cover's dark vibrant tone (the same
/// scheme the gradient reads, taken in the dark variant), lightened or
/// darkened until white on it reaches 4.5:1. A neutral dark grey without a
/// cover, or while the cover is still being read.
Color solidBackgroundFor(ColorScheme? cover) {
  if (cover == null) return const Color(0xFF262626);
  return fitLightness(cover.primaryContainer);
}

/// A flat, single-colour backdrop (no blur, no gradient, no motion).
class _SolidLayer extends StatelessWidget {
  const _SolidLayer({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: color, child: const SizedBox.expand());
}

/// The theme under a solid background: white ink for the text, icons and the
/// colour roles the player reads, so nothing drawn for a light page stays dark.
ThemeData _whiteInkTheme(ThemeData base) {
  const ink = Colors.white;
  return base.copyWith(
    brightness: Brightness.dark,
    colorScheme: base.colorScheme.copyWith(
      brightness: Brightness.dark,
      onSurface: ink,
      onSurfaceVariant: ink,
    ),
    textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
    primaryTextTheme: base.primaryTextTheme.apply(
      bodyColor: ink,
      displayColor: ink,
    ),
    iconTheme: const IconThemeData(color: ink),
  );
}

/// Gradient layer from the cover colours, or null while they are undecoded.
Widget? _gradientFor(WidgetRef ref, String path, ColorScheme scheme) {
  final cover = ref
      .watch(coverSchemeProvider((path: path, brightness: scheme.brightness)))
      .value;
  if (cover == null) return null;
  return _GradientLayer(
    key: ValueKey(('gradient', cover.primaryContainer)),
    tint: cover.primaryContainer,
  );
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

/// One UI player backdrop: the cover's dark colour at the top, fading to
/// black over the controls. A plain gradient, no blur. Without a cover, a
/// quiet dark grey.
class _OneUiLayer extends StatelessWidget {
  const _OneUiLayer({super.key, required this.tint});

  /// Null without a cover.
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final top = tint == null
        ? const Color(0xFF3A3A3F)
        : Color.lerp(tint!, const Color(0xFF1A1A1A), 0.25)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            top,
            Color.lerp(top, const Color(0xFF000000), 0.6)!,
            const Color(0xFF000000),
          ],
          stops: const [0, 0.55, 1],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// Colours of the animated Apple backdrop for [cover] (a dark vibrant scheme
/// from the album art): five hues, each pushed to a deep, saturated tone so
/// white text keeps its contrast over any of them. Without a scheme (still
/// decoding, or undecodable) a quiet grey set.
List<Color> applePalette(ColorScheme? cover) {
  if (cover == null) return _greyPalette;
  final raw = [
    cover.primary,
    cover.tertiary,
    cover.secondary,
    cover.primaryContainer,
    cover.tertiaryContainer,
  ];
  return [for (final c in raw) _deepen(c)];
}

const List<Color> _greyPalette = [
  Color(0xFF3A3A3F),
  Color(0xFF2C2C31),
  Color(0xFF45454B),
  Color(0xFF26262B),
  Color(0xFF38383D),
];

/// Keeps the hue, lifts a washed-out colour's saturation and caps the
/// lightness, so the colour is rich but dark enough for white foreground.
Color _deepen(Color c) {
  final hsl = HSLColor.fromColor(c);
  return hsl
      .withSaturation(math.max(hsl.saturation, 0.45).clamp(0.0, 0.9))
      .withLightness(hsl.lightness.clamp(0.22, 0.42))
      .toColor();
}

/// Apple Music's player backdrop: five large colour blobs from the cover
/// palette drift and swirl slowly over a near-black base, and cross-fade to
/// the next song's colours when the palette changes. Without a cover it is a
/// dark grey fade. Always dark, whatever the app brightness.
///
/// The drift is one repeating controller driving a single [CustomPainter]
/// (radial gradients, no blur filter), isolated in its own repaint boundary.
/// It stops with reduced motion and, being a normal ticker, while the screen
/// is not visible (TickerMode off).
class _AppleLayer extends StatefulWidget {
  const _AppleLayer({super.key, required this.animated, required this.palette});

  /// False without a cover: a still grey fade.
  final bool animated;

  /// Null while there is no cover.
  final List<Color>? palette;

  @override
  State<_AppleLayer> createState() => _AppleLayerState();
}

class _AppleLayerState extends State<_AppleLayer>
    with TickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 48),
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    value: 1,
  );

  late List<Color> _from = widget.palette ?? _greyPalette;
  late List<Color> _to = _from;
  bool? _reduce;
  bool _ambient = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    // Reduced / Off effects keep the colour blobs still.
    final ambient = ambientMotionEnabled(context) && context.heavyEffects;
    if (reduce == _reduce && ambient == _ambient) return;
    _reduce = reduce;
    _ambient = ambient;
    _syncDrift();
  }

  void _syncDrift() {
    // Only a cover drifts; the plain fallback stays still.
    if (!_ambient || !widget.animated) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat();
    }
  }

  @override
  void didUpdateWidget(_AppleLayer old) {
    super.didUpdateWidget(old);
    _syncDrift();
    final next = widget.palette ?? _greyPalette;
    if (listEquals(next, _to)) return;
    // Start the new fade from whatever is on screen now.
    final f = Curves.easeInOut.transform(_fade.value);
    _from = [
      for (var i = 0; i < _to.length; i++) Color.lerp(_from[i], _to[i], f)!,
    ];
    _to = next;
    if (_reduce == true) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppleTokens.dark;
    if (!widget.animated) {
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
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _BlobPainter(
              drift: _drift,
              fade: _fade,
              from: _from,
              to: _to,
              base: dark.background,
            ),
          ),
        ),
        // Darkened so the white foreground keeps its contrast on any cover.
        ColoredBox(color: dark.background.withValues(alpha: 0.28)),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                dark.background.withValues(alpha: 0),
                dark.background.withValues(alpha: 0.4),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Paints the blobs: each has its own orbit (integer frequencies, so the loop
/// is seamless), size and colour; the whole field also rocks gently.
class _BlobPainter extends CustomPainter {
  _BlobPainter({
    required this.drift,
    required this.fade,
    required this.from,
    required this.to,
    required this.base,
  }) : super(repaint: Listenable.merge([drift, fade]));

  final Animation<double> drift;
  final Animation<double> fade;
  final List<Color> from;
  final List<Color> to;
  final Color base;

  // x/y orbit frequency, phase, orbit radius (fraction of size), blob radius
  // (fraction of the longer side), anchor (fraction).
  static const _blobs =
      <
        ({
          int fx,
          int fy,
          double px,
          double py,
          double rx,
          double ry,
          double r,
          double ax,
          double ay,
        })
      >[
        (
          fx: 1,
          fy: 2,
          px: 0.0,
          py: 1.2,
          rx: 0.30,
          ry: 0.22,
          r: 0.80,
          ax: 0.30,
          ay: 0.25,
        ),
        (
          fx: 2,
          fy: 1,
          px: 2.1,
          py: 0.4,
          rx: 0.28,
          ry: 0.26,
          r: 0.70,
          ax: 0.75,
          ay: 0.35,
        ),
        (
          fx: 1,
          fy: 1,
          px: 4.0,
          py: 2.6,
          rx: 0.34,
          ry: 0.20,
          r: 0.85,
          ax: 0.40,
          ay: 0.70,
        ),
        (
          fx: 3,
          fy: 2,
          px: 1.0,
          py: 3.9,
          rx: 0.20,
          ry: 0.28,
          r: 0.62,
          ax: 0.80,
          ay: 0.80,
        ),
        (
          fx: 2,
          fy: 3,
          px: 5.2,
          py: 0.9,
          rx: 0.26,
          ry: 0.18,
          r: 0.66,
          ax: 0.15,
          ay: 0.85,
        ),
      ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = base);
    final t = drift.value * 2 * math.pi;
    final f = Curves.easeInOut.transform(fade.value);
    final longest = math.max(size.width, size.height);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(math.sin(t) * 0.22);
    canvas.translate(-size.width / 2, -size.height / 2);
    for (var i = 0; i < _blobs.length; i++) {
      final b = _blobs[i];
      final color = Color.lerp(from[i], to[i], f)!;
      final center = Offset(
        size.width * (b.ax + b.rx * math.cos(t * b.fx + b.px)),
        size.height * (b.ay + b.ry * math.sin(t * b.fy + b.py)),
      );
      final radius = longest * b.r * (1 + 0.08 * math.sin(t * 2 + i));
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: 0.95),
              color.withValues(alpha: 0.55),
              color.withValues(alpha: 0),
            ],
            stops: const [0, 0.45, 1],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BlobPainter old) =>
      old.from != from || old.to != to || old.base != base;
}
