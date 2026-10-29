import 'package:flutter/material.dart';

import '../../theme/expressive_shapes.dart';
import '../cover_art.dart';

/// Covers in one row. With [size] each tile is that wide (the share image);
/// without it the tiles share the row's width, so a narrow phone still fits.
class RecapCollage extends StatelessWidget {
  const RecapCollage({super.key, required this.paths, this.size});

  final List<String?> paths;
  final double? size;

  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final (i, path) in paths.indexed) ...[
          if (i > 0) const SizedBox(width: _gap),
          if (size != null)
            CoverArt(path: path, size: size, radius: Corners.m)
          else
            Expanded(
              child: AspectRatio(
                aspectRatio: 1,
                child: CoverArt(path: path, radius: Corners.m),
              ),
            ),
        ],
      ],
    );
  }
}
