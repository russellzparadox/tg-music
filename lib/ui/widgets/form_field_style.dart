import 'package:flutter/material.dart';

import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';
import '../theme/oneui_style.dart';

/// The decoration for a form input (a field that takes a value: a sign-in
/// code, a name, a proxy server), in every style.
///
/// The app-wide `inputDecorationTheme` is a compact pill for search bars
/// (dense, 20 px side padding, no vertical room), so a plain
/// `InputDecoration` in a form renders squashed. This one sets its own
/// padding, density and border, so the label sits above the text inside the
/// field (or on the outline in Material) and the text is centred.
InputDecoration formFieldDecoration(
  BuildContext context, {
  String? label,
  String? hint,
  String? helper,
  Widget? suffix,

  /// Shown under the field in red (a validation message for this field).
  String? error,
}) {
  const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 16);
  final scheme = Theme.of(context).colorScheme;

  if (context.isOneUi) {
    final t = context.oneUi!;
    final radius = Corners.l;
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      suffixIcon: suffix,
      errorText: error,
      isDense: false,
      contentPadding: padding,
      floatingLabelBehavior: FloatingLabelBehavior.auto,
      filled: true,
      fillColor: t.fill,
      border: _FieldBorder(radius: radius),
      enabledBorder: _FieldBorder(radius: radius),
      disabledBorder: _FieldBorder(radius: radius),
      focusedBorder: _FieldBorder(
        radius: radius,
        borderSide: BorderSide(color: t.accent, width: 2),
      ),
      errorBorder: _FieldBorder(
        radius: radius,
        borderSide: BorderSide(color: t.error, width: 2),
      ),
      focusedErrorBorder: _FieldBorder(
        radius: radius,
        borderSide: BorderSide(color: t.error, width: 2),
      ),
    );
  }

  if (context.isApple) {
    final t = context.layoutTokens;
    final radius = Corners.m;
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      suffixIcon: suffix,
      errorText: error,
      isDense: false,
      contentPadding: padding,
      floatingLabelBehavior: FloatingLabelBehavior.auto,
      filled: true,
      fillColor: t.fill,
      border: _FieldBorder(radius: radius),
      enabledBorder: _FieldBorder(radius: radius),
      disabledBorder: _FieldBorder(radius: radius),
      focusedBorder: _FieldBorder(radius: radius),
      errorBorder: _FieldBorder(
        radius: radius,
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
      focusedErrorBorder: _FieldBorder(
        radius: radius,
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
    );
  }

  // Material: the standard M3 outlined field.
  final radius = BorderRadius.circular(Corners.m);
  return InputDecoration(
    labelText: label,
    hintText: hint,
    helperText: helper,
    suffixIcon: suffix,
    errorText: error,
    isDense: false,
    contentPadding: padding,
    floatingLabelBehavior: FloatingLabelBehavior.auto,
    border: OutlineInputBorder(borderRadius: radius),
    enabledBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: scheme.outline),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: scheme.primary, width: 2),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: scheme.error),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: scheme.error, width: 2),
    ),
  );
}

/// A rounded, filled field shape that is not an outline, so the floating
/// label sits inside the field above the text instead of on its top edge.
/// The fill follows the rounded shape; the side (if any) is drawn all round.
class _FieldBorder extends InputBorder {
  const _FieldBorder({
    required this.radius,
    super.borderSide = BorderSide.none,
  });

  final double radius;

  RRect _rrect(Rect rect) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  bool get isOutline => false;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(borderSide.width);

  @override
  _FieldBorder copyWith({BorderSide? borderSide}) =>
      _FieldBorder(radius: radius, borderSide: borderSide ?? this.borderSide);

  @override
  _FieldBorder scale(double t) =>
      _FieldBorder(radius: radius, borderSide: borderSide.scale(t));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect).deflate(borderSide.width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect));

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    TextDirection? textDirection,
  }) => canvas.drawRRect(_rrect(rect), paint);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    if (borderSide.style == BorderStyle.none) return;
    canvas.drawRRect(
      _rrect(rect).deflate(borderSide.width / 2),
      borderSide.toPaint(),
    );
  }
}
