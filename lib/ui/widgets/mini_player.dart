import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../screens/now_playing_screen.dart';
import 'cover_art.dart';

/// Bar above the navigation bar, shown only while something is queued.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider);
    final track = state.current;
    if (track == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final player = ref.read(playerServiceProvider);
    final total = state.duration.inMilliseconds;
    final progress = total == 0
        ? null
        : (state.position.inMilliseconds / total).clamp(0.0, 1.0);

    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: InkWell(
        onTap: () => openNowPlaying(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(value: progress, minHeight: 2),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                children: [
                  CoverArt(path: track.coverPath, size: 44),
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
                          style: theme.textTheme.titleSmall,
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
                  if (state.buffering)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    )
                  else
                    IconButton(
                      tooltip: state.playing ? 'Pause' : 'Play',
                      icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
                      onPressed: () => player.togglePlay(),
                    ),
                  IconButton(
                    tooltip: 'Next',
                    icon: const Icon(Icons.skip_next),
                    onPressed: () => player.next(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
