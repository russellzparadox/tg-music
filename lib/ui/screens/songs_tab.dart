import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/downloaded_only_providers.dart';
import '../../state/providers.dart';
import '../../state/selection_providers.dart';
import '../../state/songs_chat_filter_provider.dart';
import '../../state/telegram_connection_providers.dart';
import '../../state/sources_providers.dart';
import '../../state/sort_filter_providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../util/selection_sync.dart';
import '../widgets/apple_list.dart';
import '../widgets/async_body.dart';
import '../widgets/empty_library.dart';
import '../widgets/message_view.dart';
import '../widgets/oneui_shell.dart';
import '../widgets/sort_filter_bar.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';

/// Chat ids the Songs filter applies to: the saved selection, minus chats that
/// are no longer source chats. Before the chats load, the saved selection.
final _effectiveChatIdsProvider = Provider<Set<int>>((ref) {
  final selected = ref.watch(songsChatFilterProvider);
  final known = ref.watch(filterChatsProvider).value;
  if (known == null) return selected;
  // "On this device" and "YouTube Music" are known while they have songs.
  final ids = {
    for (final c in known) c.chatId,
    ...ref.watch(sourceFilterIdsProvider),
  };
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
    // Offline, the Downloaded only filter applies even when it is not chosen.
    final offline = ref.watch(isOfflineProvider);
    final prefs = ref.watch(trackListPrefsProvider('songs'));
    final downloadedOnly = offline || prefs.downloadedOnly;
    final query = prefs
        .applyTo(const LibraryQuery())
        .copyWith(
          chatIds: ref.watch(_effectiveChatIdsProvider),
          downloadedOnly: downloadedOnly,
          cachedYoutubeIds: downloadedOnly
              ? (ref.watch(cachedYoutubeIdsProvider).value ?? const <String>{})
              : const <String>{},
        );
    final tracks = ref.watch(libraryTracksProvider(query));
    final current = ref.watch(currentTrackIdProvider);
    final downloads = ref.watch(downloadsByFileProvider);
    final selection = ref.watch(selectionProvider);
    final selecting = selection.active && selection.scope == 'songs';
    final selectionNotifier = ref.read(selectionProvider.notifier);

    // With songs to show, the sort bar (with the chat chip) is the first item of
    // the list itself, so everything scrolls under the header. Otherwise
    // (loading, empty, error) they sit below an inset.
    final scrollBars = tracks.value?.isNotEmpty ?? false;
    return Stack(
      children: [
        Column(
          children: [
            if (!scrollBars) SizedBox(height: context.appleTopInset),
            if (!scrollBars)
              const SortFilterBar(scope: 'songs', chatFilter: true),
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
                    if (!filtered) return const EmptyLibraryView();
                    return MessageView(
                      icon: Icons.library_music_outlined,
                      title: 'No songs match these filters',
                      action: FilledButton.tonal(
                        onPressed: () {
                          ref
                              .read(trackListPrefsProvider('songs').notifier)
                              .set(
                                prefs.copyWith(
                                  favoritesOnly: false,
                                  downloadedOnly: false,
                                ),
                              );
                          ref.read(songsChatFilterProvider.notifier).clear();
                        },
                        child: const Text('Clear filters'),
                      ),
                    );
                  }
                  // Play / Shuffle pills lead the list, and the floating bars
                  // set the inset.
                  final pills = 1;
                  final bars = scrollBars ? 1 : 0;
                  final lead = bars + pills;
                  return ListView.builder(
                    padding: EdgeInsets.only(
                      top: context.appleTopInset,
                      bottom: 16 + context.appleBottomInset,
                    ),
                    itemCount: list.length + lead,
                    itemBuilder: (context, index) {
                      if (bars == 1 && index == 0) {
                        return const SortFilterBar(
                          scope: 'songs',
                          chatFilter: true,
                        );
                      }
                      if (pills == 1 && index == bars) {
                        // Kept while selecting so the rows do not jump.
                        return ApplePillButtons(
                          enabled: !selecting,
                          onPlay: () => ref
                              .read(playerServiceProvider)
                              .playQueue(list, startIndex: 0),
                          onShuffle: () => _shuffleAll(ref, list),
                        );
                      }
                      final i = index - lead;
                      final track = list[i];
                      return oneUiCardRow(
                        context,
                        index: i,
                        count: list.length,
                        child: TrackTile(
                          key: ValueKey(track.id),
                          track: track,
                          staggerIndex: i,
                          isCurrent: track.id == current,
                          download: downloads[track.fileId],
                          selectionMode: selecting,
                          selected:
                              selecting && selection.ids.contains(track.id),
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
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}
