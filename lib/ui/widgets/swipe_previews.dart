import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/track.dart';
import '../theme/apple_style.dart';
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
///
/// In Apple style it is only the pill's content (rounded-rect cover, title
/// over artist), laid out exactly like [AppleMiniRow]: the glass pill stays
/// put and this slides inside it. Material style draws a tonal card with the
/// selected expressive cover shape.
class MiniPlayerNeighbor extends StatelessWidget {
  const MiniPlayerNeighbor({
    super.key,
    required this.track,
    this.coverSize = 48,
  });

  final Track track;

  /// Apple style: the cover edge, so the neighbour matches the (possibly
  /// minimised) pill.
  final double coverSize;

  @override
  Widget build(BuildContext context) {
    if (context.isApple) {
      return ExcludeSemantics(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppleMiniRow(track: track, coverSize: coverSize),
        ),
      );
    }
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

/// The Apple mini player's content: cover (48 px, radius 6) and title over
/// artist. Shared by the live pill and the swipe neighbours so both are
/// pixel-identical.
class AppleMiniRow extends StatelessWidget {
  const AppleMiniRow({
    super.key,
    required this.track,
    this.coverSize = 48,
    this.live = false,
  });

  final Track track;
  final double coverSize;

  /// The live row: the cover is a Hero and the next cover is precached.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget cover = CoverArt(
      path: track.coverPath,
      trackId: track.id,
      precacheNext: live,
      size: coverSize,
      radius: AppleTokens.artRadius,
    );
    if (live) cover = Hero(tag: 'cover-${track.id}', child: cover);
    return Row(
      children: [
        cover,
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
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The Apple Now Playing artwork frame: rounded rect (large radius) with the
/// soft drop shadow. Used by the live artwork and the swipe neighbours.
class AppleArtworkFrame extends StatelessWidget {
  const AppleArtworkFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppleTokens.largeArtRadius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x59000000),
            blurRadius: 40,
            offset: Offset(0, 20),
          ),
        ],
      ),
      child: ClipRRect(borderRadius: radius, child: child),
    );
  }
}

/// The Now Playing artwork for the neighbouring track. Apple style: the same
/// rounded rect and shadow as the live artwork; Material: the selected
/// expressive shape.
class ArtworkNeighbor extends StatelessWidget {
  const ArtworkNeighbor({super.key, required this.track});

  final Track track;

  @override
  Widget build(BuildContext context) {
    if (context.isApple) {
      return ExcludeSemantics(
        child: AspectRatio(
          aspectRatio: 1,
          child: AppleArtworkFrame(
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
