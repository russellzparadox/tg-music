import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../screens/now_playing_screen.dart';
import '../theme/expressive_shapes.dart';
import 'cover_art.dart';
import 'cover_shape_clip.dart';
import 'expressive_play_button.dart';
import '../../player/stereo_pan.dart';
import '../../state/preview_swipe_provider.dart';
import '../../state/stereo_swipe_provider.dart';
import 'swipe_previews.dart';
import 'track_swipe.dart';

/// Bar above the navigation bar, shown only while something is queued.
///
/// Gestures: swipe left for next track, swipe right for previous, swipe up to
/// open Now Playing. Taps and the buttons behave as before.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(stereoSwipeProvider); // applies the saved on/off to StereoPan
    ref.watch(previewSwipeProvider); // applies the saved on/off to PreviewPrefs
    final state = ref.watch(playerStateProvider);
    final track = state.current;
    if (track == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final player = ref.read(playerServiceProvider);
    final total = state.duration.inMilliseconds;
    final progress = total == 0
        ? null
        : (state.position.inMilliseconds / total).clamp(0.0, 1.0);

    final scheme = theme.colorScheme;
    // Neighbours in play order, for the swipe preview.
    final next = state.nextTrack;
    final previous = state.previousTrack;
    final coverPx = (48 * MediaQuery.devicePixelRatioOf(context)).round();
    precacheNeighborCover(context, next, coverPx);
    precacheNeighborCover(context, previous, coverPx);
    final card = Material(
      color: scheme.primaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.xl),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: () => openNowPlaying(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
              child: Row(
                children: [
                  // One node for the cover and text: "Now playing: X, Y. Open player".
                  Expanded(
                    child: Semantics(
                      button: true,
                      label:
                          'Now playing: ${track.title}, ${track.artist}. Open player',
                      onTap: () => openNowPlaying(context),
                      excludeSemantics: true,
                      child: Row(
                        children: [
                          Hero(
                            tag: 'cover-${track.id}',
                            child: CoverShapeClip(
                              child: CoverArt(
                                path: track.coverPath,
                                trackId: track.id,
                                precacheNext: true,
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
                  ExpressivePlayButton(
                    size: 48,
                    playing: state.playing,
                    loading: state.buffering,
                    onPressed: () => player.togglePlay(),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Next',
                    color: scheme.onPrimaryContainer,
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: () => player.next(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(2),
                  backgroundColor: scheme.onPrimaryContainer.withValues(
                    alpha: 0.2,
                  ),
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: TrackSwipe(
        contentKey: track.id,
        nextPreview: next == null ? null : MiniPlayerNeighbor(track: next),
        previousPreview: previous == null
            ? null
            : MiniPlayerNeighbor(track: previous),
        onDragProgress: (dx) {
          StereoPan.onDragProgress(dx);
          player.swipePreviewUpdate(dx);
        },
        onSwipeCommit: (_) => player.swipePreviewCommit(),
        onSettled: player.swipePreviewEnd,
        onNext: () => player.next(),
        onPrevious: () => player.previous(),
        onSwipeUp: () => openNowPlaying(context),
        child: card,
      ),
    );
  }
}
