import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/tg_chat.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../../state/selection_providers.dart';
import '../../state/songs_chat_filter_provider.dart';
import '../../state/sort_filter_providers.dart';
import '../../state/ui_providers.dart';
import 'chat_picker_screen.dart';
import '../util/selection_sync.dart';
import '../widgets/async_body.dart';
import '../widgets/message_view.dart';
import '../widgets/sort_filter_bar.dart';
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
/// Long press starts a multi-select (scope 'songs'); the Home shell shows the
/// selection bar while it is active.
class SongsTab extends ConsumerWidget {
  const SongsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref
        .watch(trackListPrefsProvider('songs'))
        .applyTo(const LibraryQuery())
        .copyWith(chatIds: ref.watch(_effectiveChatIdsProvider));
    final tracks = ref.watch(libraryTracksProvider(query));
    final current = ref.watch(currentTrackIdProvider);
    final downloads = ref.watch(downloadsByFileProvider);
    final selection = ref.watch(selectionProvider);
    final selecting = selection.active && selection.scope == 'songs';
    final selectionNotifier = ref.read(selectionProvider.notifier);

    return Stack(
      children: [
        Column(
          children: [
            const SortFilterBar(scope: 'songs'),
            const _ChatChips(),
            Expanded(
              child: AsyncBody<List<Track>>(
                value: tracks,
                skeleton: true,
                onRetry: () => ref.invalidate(libraryTracksProvider(query)),
                builder: (list) {
                  if (selecting) syncSelectionVisible(context, ref, list);
                  if (list.isEmpty) {
                    final filtered =
                        query.favoritesOnly ||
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
                        selectionMode: selecting,
                        selected: selecting && selection.ids.contains(track.id),
                        onTap: selecting
                            ? () => selectionNotifier.toggle(track.id)
                            : () => ref
                                  .read(playerServiceProvider)
                                  .playQueue(list, startIndex: i),
                        onLongPress: () {
                          if (selecting) {
                            selectionNotifier.toggle(track.id);
                            return;
                          }
                          HapticFeedback.selectionClick();
                          selectionNotifier.start('songs', list, track.id);
                        },
                        // Hidden by TrackTile while selecting.
                        onMore: () => showTrackActions(context, ref, track),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
        if (!selecting && (tracks.value ?? const <Track>[]).isNotEmpty)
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
