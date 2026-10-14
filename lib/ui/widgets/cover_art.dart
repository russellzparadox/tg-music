import 'dart:io';

import 'package:flutter/material.dart';

/// Cover image from a local file, with a tonal placeholder icon when there is
/// no cover or it fails to load. Expands to fill its parent when [size] is null.
class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    this.path,
    this.size,
    this.radius = 8,
    this.icon = Icons.music_note,
  });

  final String? path;
  final double? size;
  final double radius;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          icon,
          size: (size ?? 96) * 0.5,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );

    Widget image = placeholder;
    if (path != null && path!.isNotEmpty) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      image = Image.file(
        File(path!),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: size == null ? null : (size! * dpr).round(),
        errorBuilder: (_, _, _) => placeholder,
      );
    }

    final box = size == null
        ? SizedBox.expand(child: image)
        : SizedBox(width: size, height: size, child: image);
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: box);
  }
}
