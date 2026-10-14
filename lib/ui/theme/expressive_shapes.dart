import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

/// M3 Expressive corner radius scale.
abstract final class Corners {
  static const double xs = 4, s = 8, m = 12, l = 16, lg = 20, xl = 28, xxl = 48;
  static const double full = 999;
}

/// Radius pattern for a tile in a connected, segmented list: big outer
/// corners, small inner corners.
BorderRadius groupedRadius(
  int index,
  int count, {
  double outer = 24,
  double inner = 6,
}) {
  final first = index == 0;
  final last = index == count - 1;
  return BorderRadius.vertical(
    top: Radius.circular(first ? outer : inner),
    bottom: Radius.circular(last ? outer : inner),
  );
}

/// Clips a child to a [RoundedPolygon] (normalised to the unit square).
class PolygonClipper extends CustomClipper<Path> {
  const PolygonClipper(this.polygon);
  final RoundedPolygon polygon;

  @override
  Path getClip(Size size) => polygon.toPath().transform(
    Matrix4.diagonal3Values(size.width, size.height, 1).storage,
  );

  @override
  bool shouldReclip(PolygonClipper old) => old.polygon != polygon;
}

/// Clips to a [Morph] at an animated progress (0 = start shape, 1 = end shape).
class MorphClipper extends CustomClipper<Path> {
  MorphClipper(this.morph, this.progress) : super(reclip: progress);
  final Morph morph;
  final Animation<double> progress;

  @override
  Path getClip(Size size) => morph
      .toPath(progress: progress.value.clamp(0.0, 1.0))
      .transform(Matrix4.diagonal3Values(size.width, size.height, 1).storage);

  @override
  bool shouldReclip(MorphClipper old) =>
      old.morph != morph || old.progress != progress;
}
