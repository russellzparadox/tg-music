import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/track.dart';
import '../theme/expressive_shapes.dart';
import 'cover_art.dart';
import 'cover_shape_clip.dart';

/// Decodes [track]'s cover ahead of time, at the size [CoverArt] will ask for,
/// so a swipe shows the neighbour's cover instantly. Safe to call on every
/// build: a cover that was already handed over is skipped.
void precacheNeighborCover(BuildContext context, Track? track, int width) {
  final path = track?.coverPath;
  if (path == null || path.isEmpty) return;
  final key = '$path@$width';
  if (_precached.contains(key)) return;
  _precached.add(key);
  if (_precached.length > 16) _precached.remove(_precached.first);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    precacheImage(
      ResizeImage(FileImage(File(path)), width: width),
      context,
      onError: (_, _) => _precached.remove(key),
    );
  });
}

final Set<String> _precached = <String>{};

/// The mini player card for the neighbouring track, shown beside the real one
/// while the user swipes. Decorative: no taps, no live progress.
class MiniPlayerNeighbor extends StatelessWidget {
  const MiniPlayerNeighbor({super.key, required this.track});

  final Track track;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ExcludeSemantics(
      child: Material(
        color: scheme.primaryContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.xl),
        ),
        clipBehavior: Clip.antiAlias,
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 48,
                  // Same shape as the mini player's own cover (the setting).
                  child: CoverShapeClip(
                    child: CoverArt(
                      path: track.coverPath,
                      trackId: track.id,
                      size: 48,
                      radius: 0,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onPrimaryContainer.withValues(
                            alpha: 0.75,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The Now Playing artwork for the neighbouring track.
class ArtworkNeighbor extends StatelessWidget {
  const ArtworkNeighbor({super.key, required this.track});

  final Track track;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: 1,
        // Same shape as the Now Playing artwork (the setting).
        child: CoverShapeClip(
          child: CoverArt(
            path: track.coverPath,
            trackId: track.id,
            radius: 0,
            icon: Icons.music_note,
          ),
        ),
      ),
    );
  }
}
