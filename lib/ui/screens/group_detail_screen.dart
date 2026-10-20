import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/downloaded_only_providers.dart';
import '../../state/providers.dart';
import '../../state/telegram_connection_providers.dart';
import '../../state/selection_providers.dart';
import '../../state/sort_filter_providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../util/format.dart';
import '../util/selection_sync.dart';
import '../widgets/add_to_playlist_sheet.dart';
import '../widgets/apple_list.dart';
import '../widgets/async_body.dart';
import '../widgets/cover_art.dart';
import '../widgets/export_actions.dart';
import '../widgets/message_view.dart';
import '../widgets/oneui_shell.dart';
import '../widgets/selection_bar.dart';
import '../widgets/sort_filter_bar.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';

/// Overflow menu entries on the group screen.
enum _GroupAction { exportDownloaded, addAll }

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
    // Only sort and direction apply here: the Favorites / Downloaded chips
    // are a Songs-tab filter, so they are ignored for a group.
    final groupScope = 'group:${field.name}';
    final sortPrefs = ref.watch(trackListPrefsProvider(groupScope));
    // Offline, only the songs that play with no network are listed.
    final offline = ref.watch(isOfflineProvider);
    final query = libraryQueryForGroup(field, groupKey).copyWith(
      sort: sortPrefs.sort,
      descending: sortPrefs.descending,
      downloadedOnly: offline,
      cachedYoutubeIds: offline
          ? (ref.watch(cachedYoutubeIdsProvider).value ?? const <String>{})
          : const <String>{},
    );
    final tracks = ref.watch(libraryTracksProvider(query));
    final current = ref.watch(currentTrackIdProvider);
    final downloads = ref.watch(downloadsByFileProvider);
    final selection = ref.watch(selectionProvider);
    final selecting = selection.active && selection.scope == 'group';
    final selectionNotifier = ref.read(selectionProvider.notifier);
    final theme = Theme.of(context);
    final list = tracks.value;
    final canPlay = list != null && list.isNotEmpty;
    final cover = list
        ?.map((t) => t.coverPath)
        .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null);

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

    // The track rows; the album header is the first item.
    Widget buildList(List<Track> items, Widget? header) {
      final lead = header == null ? 0 : 1;
      if (items.isEmpty) {
        return ListView(
          children: [
            ?header,
            SizedBox(
              height: 280,
              child: MessageView(
                icon: Icons.music_off_outlined,
                title: 'No songs here',
                message: offline
                    ? 'Only downloaded songs show offline. None are saved here.'
                    : null,
              ),
            ),
          ],
        );
      }
      return ListView.builder(
        padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
        itemCount: items.length + lead,
        itemBuilder: (context, index) {
          if (lead == 1 && index == 0) return header;
          final i = index - lead;
          final track = items[i];
          return oneUiCardRow(
            context,
            index: i,
            count: items.length,
            child: TrackTile(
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
                        .playQueue(items, startIndex: i),
              onLongPress: () {
                if (selecting) {
                  selectionNotifier.toggle(track.id);
                  return;
                }
                HapticFeedback.selectionClick();
                selectionNotifier.start('group', items, track.id);
              },
              // Hidden by TrackTile while selecting.
              onMore: () => showTrackActions(context, ref, track),
            ),
          );
        },
      );
    }

    final header = AppleDetailHeader(
      art: CoverArt(path: cover, icon: Icons.album),
      title: label,
      subtitle: subtitle,
      meta: list == null
          ? null
          : '${songCountLabel(list.length)} · ${formatDuration(list.fold(Duration.zero, (a, t) => a + t.duration))}',
      canPlay: canPlay,
      onPlay: () => play(shuffle: false),
      onShuffle: () => play(shuffle: true),
    );
    // Offline, the list holds only downloaded songs: say so under the header.
    final listHeader = offline
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Offline: showing downloaded songs',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          )
        : header;

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) selectionNotifier.clear();
      },
      child: Scaffold(
        appBar: selecting
            ? PreferredSize(
                preferredSize: Size.fromHeight(
                  64 + MediaQuery.paddingOf(context).top,
                ),
                child: const SelectionTopBar(),
              )
            : AppBar(
                title: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  SortMenuButton(scope: groupScope),
                  PopupMenuButton<_GroupAction>(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_vert),
                    enabled: canPlay,
                    onSelected: (action) {
                      final all = list;
                      if (all == null || all.isEmpty) return;
                      switch (action) {
                        case _GroupAction.exportDownloaded:
                          exportTracksWithUi(
                            context,
                            ref,
                            all.where((t) => t.isDownloaded).toList(),
                            label: label,
                          );
                        case _GroupAction.addAll:
                          showAddToPlaylistSheet(context, ref, all);
                      }
                    },
                    itemBuilder: (_) {
                      final hasDownloaded =
                          list?.any((t) => t.isDownloaded) ?? false;
                      return [
                        PopupMenuItem<_GroupAction>(
                          value: _GroupAction.exportDownloaded,
                          enabled: hasDownloaded,
                          // Helper text says why the item is off when nothing is local.
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Save downloaded songs to phone'),
                              if (!hasDownloaded)
                                Text(
                                  'Download songs first',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const PopupMenuItem<_GroupAction>(
                          value: _GroupAction.addAll,
                          child: Text('Add all to playlist'),
                        ),
                      ];
                    },
                  ),
                ],
              ),
        body: AsyncBody<List<Track>>(
          value: tracks,
          skeleton: true,
          onRetry: () => ref.invalidate(libraryTracksProvider(query)),
          builder: (items) {
            if (selecting) syncSelectionVisible(context, ref, items);
            return buildList(items, listHeader);
          },
        ),
      ),
    );
  }
}
