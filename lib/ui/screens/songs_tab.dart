import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../util/format.dart';
import '../widgets/async_body.dart';
import '../widgets/message_view.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';

/// All songs, with sort and Favorites / Downloaded filters.
class SongsTab extends ConsumerWidget {
  const SongsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(songsQueryProvider);
    final tracks = ref.watch(libraryTracksProvider(query));
    final current = ref.watch(currentTrackIdProvider);
    final download = ref.watch(activeDownloadProvider);

    return Column(
      children: [
        _Toolbar(query: query),
        Expanded(
          child: AsyncBody<List<Track>>(
            value: tracks,
            onRetry: () => ref.invalidate(libraryTracksProvider(query)),
            builder: (list) {
              if (list.isEmpty) {
                return MessageView(
                  icon: Icons.library_music_outlined,
                  title: query.favoritesOnly || query.downloadedOnly
                      ? 'No songs match these filters'
                      : 'No songs yet',
                  message: query.favoritesOnly || query.downloadedOnly
                      ? null
                      : 'Pick chats in Settings to import their music.',
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final track = list[i];
                  return TrackTile(
                    key: ValueKey(track.id),
                    track: track,
                    isCurrent: track.id == current,
                    download: download,
                    onTap: () => ref
                        .read(playerServiceProvider)
                        .playQueue(list, startIndex: i),
                    onLongPress: () => showTrackActions(context, ref, track),
                    onMore: () => showTrackActions(context, ref, track),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Toolbar extends ConsumerWidget {
  const _Toolbar({required this.query});

  final LibraryQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(songsQueryProvider.notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        shape: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      FilterChip(
                        shape: const StadiumBorder(),
                        side: BorderSide.none,
                        avatar: const Icon(Icons.favorite_outline, size: 18),
                        label: const Text('Favorites'),
                        selected: query.favoritesOnly,
                        onSelected: (v) =>
                            notifier.set(query.copyWith(favoritesOnly: v)),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        shape: const StadiumBorder(),
                        side: BorderSide.none,
                        avatar: const Icon(Icons.download_done_outlined, size: 18),
                        label: const Text('Downloaded'),
                        selected: query.downloadedOnly,
                        onSelected: (v) =>
                            notifier.set(query.copyWith(downloadedOnly: v)),
                      ),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<TrackSort>(
                tooltip: 'Sort by',
                icon: const Icon(Icons.sort),
                initialValue: query.sort,
                onSelected: (s) => notifier.set(query.copyWith(sort: s)),
                itemBuilder: (_) => [
                  for (final s in TrackSort.values)
                    CheckedPopupMenuItem<TrackSort>(
                      value: s,
                      checked: s == query.sort,
                      child: Text(sortLabel(s)),
                    ),
                ],
              ),
              IconButton.filledTonal(
                tooltip: query.descending ? 'Descending' : 'Ascending',
                icon: Icon(query.descending
                    ? Icons.arrow_downward
                    : Icons.arrow_upward),
                onPressed: () =>
                    notifier.set(query.copyWith(descending: !query.descending)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
