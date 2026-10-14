import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/tg_chat.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../../state/songs_chat_filter_provider.dart';
import '../../state/ui_providers.dart';
import 'chat_picker_screen.dart';
import '../util/format.dart';
import '../widgets/async_body.dart';
import '../widgets/message_view.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';

/// Chat ids the Songs filter applies to: the saved selection, minus chats that
/// are no longer source chats. Before the chats load, the saved selection.
final _effectiveChatIdsProvider = Provider<Set<int>>((ref) {
  final selected = ref.watch(songsChatFilterProvider);
  final known = ref.watch(sourceChatsProvider).value;
  if (known == null) return selected;
  final ids = {for (final c in known) c.chatId};
  return selected.where(ids.contains).toSet();
});

/// All songs, with sort, Favorites / Downloaded and source chat filters.
class SongsTab extends ConsumerWidget {
  const SongsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref
        .watch(songsQueryProvider)
        .copyWith(chatIds: ref.watch(_effectiveChatIdsProvider));
    final tracks = ref.watch(libraryTracksProvider(query));
    final current = ref.watch(currentTrackIdProvider);
    final downloads = ref.watch(downloadsByFileProvider);

    return Stack(
      children: [
        Column(
          children: [
            _Toolbar(query: query),
            const _ChatChips(),
            Expanded(
              child: AsyncBody<List<Track>>(
                value: tracks,
                skeleton: true,
                onRetry: () => ref.invalidate(libraryTracksProvider(query)),
                builder: (list) {
                  if (list.isEmpty) {
                    final filtered = query.favoritesOnly ||
                        query.downloadedOnly ||
                        query.chatIds.isNotEmpty;
                    return MessageView(
                      icon: Icons.library_music_outlined,
                      title: filtered
                          ? 'No songs match these filters'
                          : 'No songs yet',
                      message: filtered
                          ? null
                          : 'Choose the chats that contain your music.',
                      action: filtered
                          ? null
                          : FilledButton.tonal(
                              onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const ChatPickerScreen(),
                                ),
                              ),
                              child: const Text('Choose chats'),
                            ),
                    );
                  }
                  return ListView.builder(
                    // Clears the Shuffle button floating over the last row.
                    padding: const EdgeInsets.only(bottom: 88),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final track = list[i];
                      return TrackTile(
                        key: ValueKey(track.id),
                        track: track,
                        isCurrent: track.id == current,
                        download: downloads[track.fileId],
                        onTap: () => ref
                            .read(playerServiceProvider)
                            .playQueue(list, startIndex: i),
                        onLongPress: () =>
                            showTrackActions(context, ref, track),
                        onMore: () => showTrackActions(context, ref, track),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
        if ((tracks.value ?? const <Track>[]).isNotEmpty)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              heroTag: 'shuffle-all',
              onPressed: () {
                final list = tracks.value!;
                final player = ref.read(playerServiceProvider);
                player.setShuffle(true);
                player.playQueue(
                  list,
                  startIndex: Random().nextInt(list.length),
                );
              },
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('Shuffle'),
            ),
          ),
      ],
    );
  }
}

/// "All chats" plus one multi-select chip per source chat, with its track count.
class _ChatChips extends ConsumerWidget {
  const _ChatChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chats = ref.watch(sourceChatsProvider).value ?? const <SourceChat>[];
    if (chats.isEmpty) return const SizedBox.shrink();
    final selected = ref.watch(_effectiveChatIdsProvider);
    final notifier = ref.read(songsChatFilterProvider.notifier);

    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Center(
            child: FilterChip(
              shape: const StadiumBorder(),
              side: BorderSide.none,
              showCheckmark: false,
              label: const Text('All chats'),
              selected: selected.isEmpty,
              onSelected: (_) => notifier.clear(),
            ),
          ),
          for (final chat in chats) ...[
            const SizedBox(width: 8),
            Center(
              child: FilterChip(
                key: ValueKey('chat-chip-${chat.chatId}'),
                shape: const StadiumBorder(),
                side: BorderSide.none,
                showCheckmark: false,
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: Text(
                    '${chat.title} · ${chat.trackCount}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                selected: selected.contains(chat.chatId),
                onSelected: (_) => notifier.toggle(chat.chatId),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Toolbar extends ConsumerWidget {
  const _Toolbar({required this.query});

  final LibraryQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(songsQueryProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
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
                    showCheckmark: false,
                    avatar: Icon(
                      query.favoritesOnly
                          ? Icons.check
                          : Icons.favorite_outline,
                      size: 18,
                    ),
                    label: const Text('Favorites'),
                    selected: query.favoritesOnly,
                    onSelected: (v) =>
                        notifier.set(query.copyWith(favoritesOnly: v)),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    shape: const StadiumBorder(),
                    side: BorderSide.none,
                    showCheckmark: false,
                    avatar: Icon(
                      query.downloadedOnly
                          ? Icons.check
                          : Icons.download_done_outlined,
                      size: 18,
                    ),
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
          IconButton(
            tooltip: query.descending ? 'Descending' : 'Ascending',
            color: scheme.onSurfaceVariant,
            icon: Icon(
              query.descending ? Icons.arrow_downward : Icons.arrow_upward,
            ),
            onPressed: () =>
                notifier.set(query.copyWith(descending: !query.descending)),
          ),
        ],
      ),
    );
  }
}
