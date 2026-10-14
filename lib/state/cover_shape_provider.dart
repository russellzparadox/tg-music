import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import 'storage_providers.dart';

const String coverShapePrefKey = 'cover_shape';

/// Shapes the player covers (Now Playing artwork and mini player cover) can
/// be clipped to. List rows and album grids keep their rounded rectangles.
enum CoverShape {
  cookie('Cookie'),
  circle('Circle'),
  roundedSquare('Rounded square'),
  square('Square'),
  flower('Flower'),
  arch('Arch');

  const CoverShape(this.label);

  final String label;

  /// Unit-square polygon used for clipping and morphing.
  RoundedPolygon get polygon => switch (this) {
        CoverShape.cookie => MaterialShapes.cookie9Sided,
        CoverShape.circle => MaterialShapes.circle,
        CoverShape.roundedSquare => MaterialShapes.square,
        CoverShape.square => _sharpSquare,
        CoverShape.flower => MaterialShapes.flower,
        CoverShape.arch => MaterialShapes.arch,
      };

  static CoverShape fromName(String? name) {
    for (final v in CoverShape.values) {
      if (v.name == name) return v;
    }
    return CoverShape.cookie;
  }
}

final RoundedPolygon _sharpSquare = RoundedPolygon.rectangle(
  width: 1,
  height: 1,
  rounding: CornerRounding.unrounded,
  centerX: 0.5,
  centerY: 0.5,
);

/// The "Cover shape" setting (default: cookie). Persisted through
/// SharedPreferences like the other settings notifiers.
final coverShapeProvider = NotifierProvider<CoverShapeNotifier, CoverShape>(
  CoverShapeNotifier.new,
);

class CoverShapeNotifier extends Notifier<CoverShape> {
  @override
  CoverShape build() {
    try {
      return CoverShape.fromName(
        ref.read(sharedPreferencesProvider).getString(coverShapePrefKey),
      );
    } catch (_) {
      // Preferences not available (tests): keep the default.
      return CoverShape.cookie;
    }
  }

  Future<void> set(CoverShape shape) async {
    state = shape;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setString(coverShapePrefKey, shape.name);
    } catch (_) {}
  }
}
