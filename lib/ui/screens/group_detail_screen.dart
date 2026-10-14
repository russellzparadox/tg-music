import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../util/format.dart';
import '../widgets/async_body.dart';
import '../widgets/cover_art.dart';
import '../widgets/message_view.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';

/// Tracks of one artist, album, genre or year, with Play and Shuffle.
class GroupDetailScreen extends ConsumerWidget {
  const GroupDetailScreen({
    super.key,
    required this.field,
    required this.groupKey,
    required this.label,
    this.subtitle,
  });

  final GroupField field;
  final String groupKey;
  final String label;
  final String? subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = libraryQueryForGroup(field, groupKey);
    final tracks = ref.watch(libraryTracksProvider(query));
    final current = ref.watch(currentTrackIdProvider);
    final download = ref.watch(activeDownloadProvider);
    final theme = Theme.of(context);
    final list = tracks.value;
    final canPlay = list != null && list.isNotEmpty;
    final cover = (list != null && list.isNotEmpty) ? list.first.coverPath : null;

    void play({required bool shuffle}) {
      if (list == null || list.isEmpty) return;
      final player = ref.read(playerServiceProvider);
      if (shuffle) {
        player.setShuffle(true);
        player.playQueue(list, startIndex: Random().nextInt(list.length));
      } else {
        player.playQueue(list, startIndex: 0);
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CoverArt(
                  path: cover,
                  size: 96,
                  shape: MaterialShapes.cookie9Sided,
                  icon: Icons.album,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (subtitle != null)
                        Text(subtitle!, style: theme.textTheme.titleSmall),
                      Text(
                        list == null
                            ? ' '
                            : '${songCountLabel(list.length)} · ${formatDuration(list.fold(Duration.zero, (a, t) => a + t.duration))}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed:
                                canPlay ? () => play(shuffle: false) : null,
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Play'),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                canPlay ? () => play(shuffle: true) : null,
                            icon: const Icon(Icons.shuffle),
                            label: const Text('Shuffle'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: AsyncBody<List<Track>>(
              value: tracks,
              skeleton: true,
              onRetry: () => ref.invalidate(libraryTracksProvider(query)),
              builder: (items) => items.isEmpty
                  ? const MessageView(
                      icon: Icons.music_off_outlined,
                      title: 'No songs here',
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: items.length,
                      itemBuilder: (context, i) {
                        final track = items[i];
                        return TrackTile(
                          key: ValueKey(track.id),
                          track: track,
                          isCurrent: track.id == current,
                          download: download,
                          onTap: () => ref
                              .read(playerServiceProvider)
                              .playQueue(items, startIndex: i),
                          onLongPress: () =>
                              showTrackActions(context, ref, track),
                          onMore: () => showTrackActions(context, ref, track),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
