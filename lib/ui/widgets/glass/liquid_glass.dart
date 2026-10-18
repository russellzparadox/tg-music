import 'dart:ui';

import 'package:flutter/material.dart';

import '../../theme/apple_style.dart';

/// Liquid Glass surface modelled on iOS 26: the backdrop is blurred and
/// saturated, a thin tint keeps it legible, a specular rim lights the top
/// edge, and an inner sheen fades down the surface. Used for floating bars,
/// pills, buttons, sheets and menus in the Apple style. Keep the API stable:
/// screens build on [LiquidGlass], the internals may get richer (lensing).
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = const BorderRadius.all(Radius.circular(999)),
    this.tint,
    this.blur = 18,
    this.onArt = false,
    this.shadow = true,
    this.pressed = false,
  });

  final Widget child;
  final BorderRadius radius;

  /// Extra tint over the glass (e.g. an accent for a selected state).
  final Color? tint;
  final double blur;

  /// Over album-art backgrounds (Now Playing, lyrics): always the clear,
  /// light-on-dark variant.
  final bool onArt;
  final bool shadow;

  /// Pressed / active: the glass brightens like iOS 26 controls do on touch.
  final bool pressed;

  static const _saturate = <double>[
    1.6, -0.3, -0.3, 0, 0, //
    -0.3, 1.6, -0.3, 0, 0, //
    -0.3, -0.3, 1.6, 0, 0, //
    0, 0, 0, 1, 0,
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.apple ?? AppleTokens.dark;
    final dark = onArt || t.isDark;
    final base = dark
        ? Colors.white.withValues(alpha: pressed ? 0.16 : 0.08)
        : Colors.white.withValues(alpha: pressed ? 0.62 : 0.48);
    final rimTop = Colors.white.withValues(alpha: dark ? 0.38 : 0.9);
    final rimBottom = Colors.white.withValues(alpha: dark ? 0.06 : 0.25);

    Widget glass = ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.compose(
          outer: const ColorFilter.matrix(_saturate),
          inner: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: tint == null ? base : Color.alphaBlend(tint!, base),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: dark ? 0.10 : 0.30),
                Colors.white.withValues(alpha: 0),
              ],
              stops: const [0, 0.55],
            ),
          ),
          child: CustomPaint(
            foregroundPainter: _RimPainter(radius, rimTop, rimBottom),
            child: child,
          ),
        ),
      ),
    );
    if (shadow) {
      glass = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.35 : 0.10),
              blurRadius: 30,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: glass,
      );
    }
    return glass;
  }
}

/// Specular rim: bright along the top edge fading to faint at the bottom.
class _RimPainter extends CustomPainter {
  _RimPainter(this.radius, this.top, this.bottom);

  final BorderRadius radius;
  final Color top;
  final Color bottom;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect).deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [top, bottom, top.withValues(alpha: top.a * 0.5)],
        stops: const [0, 0.6, 1],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.radius != radius || old.top != top || old.bottom != bottom;
}
