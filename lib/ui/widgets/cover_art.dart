import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';

/// Cover image from a local file, with a tonal placeholder icon when there is
/// no cover or it fails to load. Expands to fill its parent when [size] is null.
class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    this.path,
    this.trackId,
    this.precacheNext = false,
    this.size,
    this.radius = 16,
    this.shape,
    this.icon = Icons.music_note,
    this.url,
  });

  final String? path;

  /// A remote image (a YouTube Music cover) shown while [path] is empty. Not
  /// stored: the song's cover file is downloaded on first play.
  final String? url;

  /// When [path] is empty, Telegram's album cover thumbnail is fetched for this
  /// track in the background and stored as its cover.
  final String? trackId;

  /// Decodes the next queue entry's cover ahead of time so a swipe shows it
  /// instantly. Meant for the player covers (mini player, Now Playing).
  final bool precacheNext;
  final double? size;
  final double radius;
  final RoundedPolygon? shape;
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

    final hasCover = path != null && path!.isNotEmpty;
    Widget image = placeholder;
    if (hasCover) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      image = Image.file(
        File(path!),
        // A recycled row must not show the previous track's cover while loading.
        // Same track keeps its state (gapless update when the cover arrives
        // later); a different track gets a fresh image, never the old one.
        key: ValueKey(trackId ?? path),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: size == null ? 600 : (size! * dpr).round(),
        errorBuilder: (_, _, _) => placeholder,
      );
    } else if (url != null && url!.isNotEmpty) {
      image = Image.network(
        url!,
        key: ValueKey(url),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: size == null ? 600 : (size! * MediaQuery.devicePixelRatioOf(context)).round(),
        errorBuilder: (_, _, _) => placeholder,
      );
    } else if (trackId != null) {
      image = _ThumbTrigger(trackId: trackId!, child: placeholder);
    }
    image = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: KeyedSubtree(
        key: ValueKey(hasCover ? 'cover' : 'placeholder'),
        child: image,
      ),
    );
    if (precacheNext) {
      image = _PrecacheNext(
        width: size == null
            ? 600
            : (size! * MediaQuery.devicePixelRatioOf(context)).round(),
        child: image,
      );
    }

    final box = size == null
        ? SizedBox.expand(child: image)
        : SizedBox(width: size, height: size, child: image);
    if (shape != null) {
      return ClipPath(clipper: PolygonClipper(shape!), child: box);
    }
    // Apple style: small covers 6, large ones 10 (an explicit 0 stays square).
    final r = context.isApple && radius > 0
        ? ((size ?? 200) >= 120
              ? AppleTokens.largeArtRadius
              : AppleTokens.artRadius)
        : radius;
    return ClipRRect(borderRadius: BorderRadius.circular(r), child: box);
  }
}

/// Starts the thumbnail fetch while mounted; shows [child] meanwhile. The new
/// cover arrives through the library stream, which rebuilds the row with a path.
class _ThumbTrigger extends ConsumerWidget {
  const _ThumbTrigger({required this.trackId, required this.child});

  final String trackId;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(thumbProvider(trackId));
    return child;
  }
}

/// Warms the image cache with the next queue entry's cover.
class _PrecacheNext extends ConsumerWidget {
  const _PrecacheNext({required this.width, required this.child});

  final int width;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(
      playerStateProvider.select((s) {
        if (s.index == null) return null;
        final up = s.upcoming;
        return up.isEmpty ? null : s.queue[up.first].coverPath;
      }),
    );
    if (next != null && next.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        precacheImage(
          ResizeImage(FileImage(File(next)), width: width),
          context,
          onError: (_, _) {},
        ).ignore();
      });
    }
    return child;
  }
}
