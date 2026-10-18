import 'dart:ui';

import 'package:flutter/material.dart';

import '../../theme/apple_style.dart';
import 'effects_scope.dart';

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
    // Thin tint only: the blurred, saturated backdrop does the work, so the
    // glass reads as see-through rather than as a grey bar.
    final heavy = context.heavyEffects;
    // Without the blur nothing softens what shows through, so the surface is
    // a near-opaque tint instead of see-through glass.
    final base = heavy
        ? (dark
              ? Colors.white.withValues(alpha: pressed ? 0.18 : 0.07)
              : Colors.white.withValues(alpha: pressed ? 0.66 : 0.34))
        : (dark
              ? Color.alphaBlend(
                  Colors.white.withValues(alpha: pressed ? 0.20 : 0.10),
                  const Color(0xFF202024),
                )
              : Color.alphaBlend(
                  Colors.white.withValues(alpha: pressed ? 0.30 : 0.0),
                  const Color(0xFFF4F4F7),
                ));
    final rimTop = Colors.white.withValues(alpha: dark ? 0.42 : 0.95);
    final rimBottom = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.07);

    // Two boxes: a BoxDecoration with a gradient never paints its own colour
    // (the gradient replaces it), so the tint and the near-opaque fallback
    // fill need a layer of their own under the sheen.
    Widget surface({required Widget child}) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: tint == null ? base : Color.alphaBlend(tint!, base),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: dark ? 0.12 : 0.34),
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
    );

    Widget glass = ClipRRect(
      borderRadius: radius,
      // blur 0 skips the backdrop filter (small controls inside a bar that is
      // already glass), keeping the tint, sheen and rim.
      child: blur <= 0 || !heavy
          ? surface(child: child)
          : BackdropFilter(
              filter: ImageFilter.compose(
                outer: const ColorFilter.matrix(_saturate),
                inner: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              ),
              child: surface(child: child),
            ),
    );
    if (shadow) {
      // Painted outside the glass only: a shadow under a translucent surface
      // would show through it and turn the glass grey.
      glass = CustomPaint(
        painter: _ShadowPainter(
          radius,
          Colors.black.withValues(alpha: dark ? 0.35 : 0.12),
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
        colors: [
          top,
          bottom,
          top.withValues(alpha: top.a * 0.5),
        ],
        stops: const [0, 0.6, 1],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.radius != radius || old.top != top || old.bottom != bottom;
}

/// Soft drop shadow that is clipped away inside the shape.
class _ShadowPainter extends CustomPainter {
  _ShadowPainter(this.radius, this.color);

  final BorderRadius radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = radius.toRRect(Offset.zero & size);
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Rect.fromLTWH(-80, -80, size.width + 160, size.height + 200))
        ..addRRect(rrect),
    );
    canvas.drawRRect(
      rrect.shift(const Offset(0, 10)),
      Paint()
        ..color = color
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShadowPainter old) =>
      old.radius != radius || old.color != color;
}
