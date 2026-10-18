import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../../state/selection_providers.dart';
import '../../state/songs_chat_filter_provider.dart';
import '../../state/sort_filter_providers.dart';
import '../../state/ui_providers.dart';
import 'chat_picker_screen.dart';
import '../theme/apple_style.dart';
import '../util/selection_sync.dart';
import '../widgets/apple_list.dart';
import '../widgets/async_body.dart';
import '../widgets/chat_filter_sheet.dart';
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

/// Turns shuffle on and starts from a random song of [list].
void _shuffleAll(WidgetRef ref, List<Track> list) {
  final player = ref.read(playerServiceProvider);
  player.setShuffle(true);
  player.playQueue(list, startIndex: Random().nextInt(list.length));
}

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

    // Apple style: with songs to show, the sort bar and chat chip are the
    // first items of the list itself, so everything scrolls under the glass
    // header. Otherwise (loading, empty, error) they sit below an inset.
    final apple = context.isApple;
    final scrollBars = apple && (tracks.value?.isNotEmpty ?? false);
    return Stack(
      children: [
        Column(
          children: [
            if (apple && !scrollBars) SizedBox(height: context.appleTopInset),
            if (!scrollBars) ...const [
              SortFilterBar(scope: 'songs'),
              ChatFilterChip(),
            ],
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
                  // Apple style: Play / Shuffle pills lead the list instead of
                  // the floating button, and the floating bars set the inset.
                  final pills = apple && !selecting ? 1 : 0;
                  final bars = scrollBars ? 2 : 0;
                  final lead = bars + pills;
                  return ListView.builder(
                    // Clears the Shuffle button floating over the last row.
                    padding: EdgeInsets.only(
                      top: apple ? context.appleTopInset : 0,
                      bottom: apple ? 16 + context.appleBottomInset : 88,
                    ),
                    itemCount: list.length + lead,
                    itemBuilder: (context, index) {
                      if (bars == 2 && index == 0) {
                        return const SortFilterBar(scope: 'songs');
                      }
                      if (bars == 2 && index == 1) {
                        return const ChatFilterChip();
                      }
                      if (pills == 1 && index == bars) {
                        return ApplePillButtons(
                          onPlay: () => ref
                              .read(playerServiceProvider)
                              .playQueue(list, startIndex: 0),
                          onShuffle: () => _shuffleAll(ref, list),
                        );
                      }
                      final i = index - lead;
                      final track = list[i];
                      return TrackTile(
                        key: ValueKey(track.id),
                        track: track,
                        staggerIndex: i,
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
        if (!selecting &&
            !context.isApple &&
            (tracks.value ?? const <Track>[]).isNotEmpty)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              heroTag: 'shuffle-all',
              onPressed: () => _shuffleAll(ref, tracks.value!),
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('Shuffle'),
            ),
          ),
      ],
    );
  }
}
