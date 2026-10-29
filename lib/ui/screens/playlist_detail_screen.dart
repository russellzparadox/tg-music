import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/favorite_providers.dart';
import '../../state/liked_songs_providers.dart';
import '../../state/playlist_providers.dart';
import '../../state/providers.dart';
import '../../state/selection_providers.dart';
import '../../state/ui_providers.dart';
import '../../telegram/download_service.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../util/selection_sync.dart';
import '../widgets/apple_list.dart';
import '../widgets/async_body.dart';
import '../widgets/cover_art.dart';
import '../widgets/export_actions.dart';
import '../widgets/message_view.dart';
import '../widgets/mini_player.dart';
import '../widgets/playlist_name_dialog.dart';
import '../widgets/selection_bar.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';
import '../widgets/sheet_dismiss.dart';

/// Overflow entries in the playlist app bar.
enum _DetailAction { rename, delete, exportDownloaded }

/// One playlist: Play and Shuffle, then its songs in order. Songs can be
/// dragged to reorder (persisted on drop) and swiped away (with Undo). Long
/// press selects songs for bulk actions, including "Remove from playlist".
///
/// [PlaylistDetailScreen.liked] shows the virtual Liked songs playlist in a
/// read-only mode: no rename, delete, reorder or swipe; each row's menu can
/// remove the song from Liked songs (unsets favorite).
/// Height of the mini player bar on these pages: the size MiniPlayer draws at
/// in every style (its card plus the 8 dp bottom gap).
const double _miniPlayerBarHeight = 72;

class PlaylistDetailScreen extends ConsumerWidget {
  const PlaylistDetailScreen({
    super.key,
    required this.playlistId,
    required this.name,
  }) : liked = false;

  const PlaylistDetailScreen.liked({super.key})
    : playlistId = 0,
      name = 'Liked songs',
      liked = true;

  final int playlistId;
  final String name;
  final bool liked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _PlaylistDetailView(
      playlistId: playlistId,
      name: name,
      liked: liked,
    );
  }
}

class _PlaylistDetailView extends ConsumerStatefulWidget {
  const _PlaylistDetailView({
    required this.playlistId,
    required this.name,
    required this.liked,
  });

  final int playlistId;
  final String name;
  final bool liked;

  @override
  ConsumerState<_PlaylistDetailView> createState() =>
      _PlaylistDetailViewState();
}

class _PlaylistDetailViewState extends ConsumerState<_PlaylistDetailView> {
  /// Local order shown while or after the user edits, so a drop does not
  /// flicker back to the old order while the write is in flight. Replaced
  /// by each fresh value from the database.
  List<Track>? _order;
  late String _name = widget.name;

  /// The big title in the header has scrolled away, so the app bar shows it.
  bool _showTitle = false;

  bool _onScroll(ScrollNotification n, double headerHeight) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final show = n.metrics.pixels > headerHeight - kToolbarHeight;
    if (show != _showTitle) setState(() => _showTitle = show);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final provider = widget.liked
        ? likedTracksProvider
        : playlistTracksProvider(widget.playlistId);
    final async = ref.watch(provider);
    ref.listen(provider, (_, next) {
      final fresh = next.value;
      if (fresh != null && mounted) setState(() => _order = fresh);
    });

    final current = ref.watch(currentTrackIdProvider);
    final downloads = ref.watch(downloadsByFileProvider);
    final selection = ref.watch(selectionProvider);
    final selecting = selection.active && selection.scope == 'playlist';
    final selectionNotifier = ref.read(selectionProvider.notifier);
    final wide = MediaQuery.sizeOf(context).width >= 400;
    final value = _order == null ? async : AsyncData(_order!);
    final items = value.value;
    final canPlay = items != null && items.isNotEmpty;
    final hasDownloaded = items?.any((t) => t.isDownloaded) ?? false;

    void play({required bool shuffle}) {
      if (items == null || items.isEmpty) return;
      final player = ref.read(playerServiceProvider);
      if (shuffle) {
        player.setShuffle(true);
        player.playQueue(items, startIndex: Random().nextInt(items.length));
      } else {
        player.playQueue(items, startIndex: 0);
      }
    }

    final firstCover = items
        ?.map((t) => t.coverPath)
        .firstWhere((c) => c != null && c.isNotEmpty, orElse: () => null);
    // Album-style header, scrolling with the list.
    final appleHeader = AppleDetailHeader(
      art: CoverArt(path: firstCover, icon: Icons.queue_music_rounded),
      title: _name,
      meta: items == null
          ? null
          : items.isEmpty
          ? 'No songs yet'
          : '${songCountLabel(items.length)} · ${formatDuration(items.fold(Duration.zero, (a, t) => a + t.duration))}',
      canPlay: canPlay,
      onPlay: () => play(shuffle: false),
      onShuffle: () => play(shuffle: true),
    );

    // Header height at rest (cover, title, buttons), to time the app-bar title.
    final headerHeight =
        (MediaQuery.sizeOf(context).width * 0.64).clamp(160.0, 320.0) + 140;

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
                child: SelectionTopBar(
                  onRemove: widget.liked ? null : _removeSelected,
                ),
              )
            : AppBar(
                // Fades in once the header's own title has scrolled away.
                title: AnimatedOpacity(
                  opacity: _showTitle ? 1 : 0,
                  duration: reduceMotion(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  child: Text(
                    _name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                actions: [
                  if (!widget.liked)
                    PopupMenuButton<_DetailAction>(
                      tooltip: 'More',
                      icon: const Icon(Icons.more_vert),
                      onSelected: (action) =>
                          _onAction(action, items ?? const []),
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: _DetailAction.rename,
                          child: Text('Rename'),
                        ),
                        const PopupMenuItem(
                          value: _DetailAction.delete,
                          child: Text('Delete playlist'),
                        ),
                        PopupMenuItem(
                          value: _DetailAction.exportDownloaded,
                          enabled: hasDownloaded,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Save downloaded songs to phone'),
                              if (!hasDownloaded)
                                Text(
                                  'Download songs first',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
        // The mini player stays reachable on every library page. It is given
        // its own height: MiniPlayer fills whatever height it is offered.
        bottomNavigationBar: current == null
            ? null
            : const SafeArea(
                top: false,
                child: SizedBox(
                  height: _miniPlayerBarHeight,
                  child: MiniPlayer(),
                ),
              ),
        body: NotificationListener<ScrollNotification>(
          onNotification: (n) => _onScroll(n, headerHeight),
          child: AsyncBody<List<Track>>(
            value: value,
            skeleton: true,
            onRetry: () => ref.invalidate(provider),
            builder: (list) {
              if (selecting) syncSelectionVisible(context, ref, list);
              if (list.isEmpty) {
                return ListView(
                  children: [
                    appleHeader,
                    SizedBox(
                      height: 280,
                      child: MessageView(
                        icon: widget.liked
                            ? Icons.favorite_border_rounded
                            : Icons.queue_music_rounded,
                        title: widget.liked
                            ? 'No liked songs yet'
                            : 'This playlist is empty',
                        message: widget.liked
                            ? 'Tap the heart on a song to add it here.'
                            : 'Add songs from a song\'s More menu.',
                      ),
                    ),
                  ],
                );
              }
              if (widget.liked) {
                return _likedList(
                  list,
                  current,
                  downloads,
                  appleHeader,
                  selecting: selecting,
                  selectedIds: selection.ids,
                );
              }
              return ReorderableListView.builder(
                header: appleHeader,
                padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
                buildDefaultDragHandles: false,
                itemCount: list.length,
                onReorderItem: (oldIndex, newIndex) =>
                    _reorder(list, oldIndex, newIndex),
                itemBuilder: (context, i) {
                  final track = list[i];
                  return Dismissible(
                    key: ValueKey(track.id),
                    // No swipe while selecting, so it cannot fight the selection.
                    direction: selecting
                        ? DismissDirection.none
                        : DismissDirection.endToStart,
                    background: Container(
                      color: scheme.errorContainer,
                      alignment: AlignmentDirectional.centerEnd,
                      padding: const EdgeInsetsDirectional.only(end: 24),
                      child: Icon(
                        Icons.remove_circle_outline_rounded,
                        color: scheme.onErrorContainer,
                      ),
                    ),
                    onDismissed: (_) => _remove(list, track),
                    // Screen readers and keyboards move a row with these
                    // actions; the drag handle is the touch route.
                    child: Semantics(
                      customSemanticsActions: {
                        if (i > 0)
                          const CustomSemanticsAction(label: 'Move up'): () =>
                              _reorder(list, i, i - 1),
                        if (i < list.length - 1)
                          const CustomSemanticsAction(label: 'Move down'): () =>
                              _reorder(list, i, i + 1),
                      },
                      child: TrackTile(
                        track: track,
                        selectionMode: selecting,
                        selected: selecting && selection.ids.contains(track.id),
                        isCurrent: track.id == current,
                        download: downloads[track.fileId],
                        onTap: selecting
                            ? () => selectionNotifier.toggle(track.id)
                            : () => ref
                                  .read(playerServiceProvider)
                                  .playQueue(list, startIndex: i),
                        onLongPress: () =>
                            _longPress(list, track, selecting: selecting),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (wide)
                              Text(
                                formatDuration(track.duration),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: muted,
                                  fontFeatures: tabularFigures,
                                ),
                              ),
                            if (!selecting)
                              IconButton(
                                tooltip: 'More',
                                icon: const Icon(Icons.more_vert),
                                onPressed: () => showTrackActions(
                                  context,
                                  ref,
                                  track,
                                  onRemove: () => _remove(list, track),
                                ),
                              ),
                            if (!selecting)
                              ReorderableDragStartListener(
                                index: i,
                                child: Tooltip(
                                  message: 'Drag to reorder',
                                  child: const SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: Icon(Icons.drag_handle_rounded),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  /// Read-only list for Liked songs: tap plays from that row, the row's More
  /// button offers "Remove from Liked songs".
  Widget _likedList(
    List<Track> list,
    String? current,
    Map<int, DownloadProgress> downloads,
    Widget? header, {
    required bool selecting,
    required Set<String> selectedIds,
  }) {
    final lead = header == null ? 0 : 1;
    return ListView.builder(
      padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
      itemCount: list.length + lead,
      itemBuilder: (context, index) {
        if (lead == 1 && index == 0) return header;
        final i = index - lead;
        final track = list[i];
        return TrackTile(
          track: track,
          staggerIndex: i,
          isCurrent: track.id == current,
          download: downloads[track.fileId],
          selectionMode: selecting,
          selected: selecting && selectedIds.contains(track.id),
          onTap: selecting
              ? () => ref.read(selectionProvider.notifier).toggle(track.id)
              : () => ref
                    .read(playerServiceProvider)
                    .playQueue(list, startIndex: i),
          onLongPress: () => _longPress(list, track, selecting: selecting),
          onMore: () => _likedRowMenu(track),
        );
      },
    );
  }

  /// Long press starts a selection in the list; while selecting it toggles
  /// the row, as in Songs and album pages.
  void _longPress(List<Track> list, Track track, {required bool selecting}) {
    final notifier = ref.read(selectionProvider.notifier);
    if (selecting) {
      notifier.toggle(track.id);
      return;
    }
    HapticFeedback.selectionClick();
    notifier.start('playlist', list, track.id);
  }

  /// Bulk "Remove from playlist" from the selection bar. The selection has
  /// already cleared; the list updates at once and the rows are removed.
  Future<void> _removeSelected(List<Track> tracks) async {
    final dao = ref.read(playlistDaoProvider);
    final ids = {for (final t in tracks) t.id};
    setState(() {
      if (_order != null) {
        _order = _order!.where((t) => !ids.contains(t.id)).toList();
      }
    });
    for (final track in tracks) {
      await dao.removeTrack(widget.playlistId, track.id);
    }
  }

  void _likedRowMenu(Track track) {
    showAppSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.favorite_border_rounded),
          title: const Text('Remove from Liked songs'),
          onTap: () async {
            Navigator.of(sheetContext).pop();
            final err = await toggleFavoriteWidget(ref, track);
            if (err != null && mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(friendlyError(err))));
            }
          },
        ),
      ),
    );
  }

  /// Moves locally at once, then persists. [newIndex] is already the final
  /// index (onReorderItem). The DAO takes the ReorderableListView convention
  /// (the index before the item was removed), so map it back for a move down.
  void _reorder(List<Track> list, int oldIndex, int newIndex) {
    setState(() {
      final next = List<Track>.of(list);
      next.insert(newIndex, next.removeAt(oldIndex));
      _order = next;
    });
    final daoNewIndex = newIndex > oldIndex ? newIndex + 1 : newIndex;
    ref
        .read(playlistDaoProvider)
        .reorder(widget.playlistId, oldIndex, daoNewIndex);
  }

  void _remove(List<Track> list, Track track) {
    final index = list.indexWhere((t) => t.id == track.id);
    if (index < 0) return;
    final dao = ref.read(playlistDaoProvider);
    final playlistId = widget.playlistId;
    setState(() {
      _order = List<Track>.of(list)..removeAt(index);
    });
    dao.removeTrack(playlistId, track.id);

    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Removed from playlist'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              // Re-adding appends; move it back to where it was.
              await dao.addTracks(playlistId, [track.id]);
              await dao.reorder(playlistId, list.length - 1, index);
            },
          ),
        ),
      );
  }

  Future<void> _onAction(_DetailAction action, List<Track> items) async {
    switch (action) {
      case _DetailAction.rename:
        final others = (ref.read(playlistsProvider).value ?? const [])
            .where((p) => p.id != widget.playlistId)
            .map((p) => p.name);
        final name = await showPlaylistNameDialog(
          context,
          initialName: _name,
          takenNames: others,
        );
        if (name == null || name == _name || !mounted) return;
        setState(() => _name = name);
        await ref.read(playlistDaoProvider).rename(widget.playlistId, name);
      case _DetailAction.delete:
        final navigator = Navigator.of(context);
        final ok = await confirmDeletePlaylist(context, _name);
        if (!ok) return;
        await ref.read(playlistDaoProvider).delete(widget.playlistId);
        navigator.pop();
      case _DetailAction.exportDownloaded:
        final downloaded = items.where((t) => t.isDownloaded).toList();
        if (downloaded.isEmpty) return;
        await exportTracksWithUi(context, ref, downloaded, label: _name);
    }
  }
}
