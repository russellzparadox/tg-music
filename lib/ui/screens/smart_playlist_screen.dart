import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../data/smart_playlist.dart';
import '../../state/providers.dart';
import '../../state/smart_playlist_providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_route.dart';
import '../util/format.dart';
import '../widgets/apple_list.dart';
import '../widgets/async_body.dart';
import '../widgets/cover_art.dart';
import '../widgets/message_view.dart';
import '../widgets/mini_player.dart';
import '../widgets/playlist_name_dialog.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';
import 'smart_playlist_editor.dart';

/// Overflow entries in the app bar of a saved smart playlist.
enum _SmartAction { edit, delete }

/// Height of the mini player bar: the size MiniPlayer draws at in every style
/// (its card plus the 8 dp bottom gap). Same as the playlist detail page.
const double _miniPlayerBarHeight = 72;

/// One smart playlist: the same look as the playlist detail page (header,
/// Play and Shuffle, the songs in their sort order). The order is read-only.
/// Saved playlists have an overflow menu for Edit and Delete; built-ins have
/// none.
class SmartPlaylistScreen extends ConsumerStatefulWidget {
  const SmartPlaylistScreen({super.key, required this.playlist});

  /// The playlist to show. For a saved one, the screen shows the latest
  /// saved copy, so an edit shows up here without reopening.
  final SmartPlaylist playlist;

  @override
  ConsumerState<SmartPlaylistScreen> createState() =>
      _SmartPlaylistScreenState();
}

class _SmartPlaylistScreenState extends ConsumerState<SmartPlaylistScreen> {
  /// The big title in the header has scrolled away, so the app bar shows it.
  bool _showTitle = false;

  bool _onScroll(ScrollNotification n, double headerHeight) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final show = n.metrics.pixels > headerHeight - kToolbarHeight;
    if (show != _showTitle) setState(() => _showTitle = show);
    return false;
  }

  /// The current copy of this playlist: the saved row when it is still there,
  /// otherwise what the screen was opened with.
  SmartPlaylist _current(AsyncValue<List<SmartPlaylist>> all) {
    final id = widget.playlist.id;
    if (id == null) return widget.playlist;
    return all.value?.where((p) => p.id == id).firstOrNull ?? widget.playlist;
  }

  Future<void> _onAction(_SmartAction action, SmartPlaylist playlist) async {
    switch (action) {
      case _SmartAction.edit:
        await Navigator.of(context).push<SmartPlaylist>(
          ExpressiveRoute<SmartPlaylist>(
            builder: (_) => SmartPlaylistEditor(playlist: playlist),
          ),
        );
      case _SmartAction.delete:
        final id = playlist.id;
        if (id == null) return;
        final navigator = Navigator.of(context);
        final ok = await confirmDeletePlaylist(context, playlist.name);
        if (!ok) return;
        await ref.read(smartPlaylistDaoProvider).delete(id);
        navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final playlist = _current(ref.watch(smartPlaylistsProvider));
    final provider = smartPlaylistTracksProvider(playlist);
    final value = ref.watch(provider);
    final current = ref.watch(currentTrackIdProvider);
    final downloads = ref.watch(downloadsByFileProvider);
    final wide = MediaQuery.sizeOf(context).width >= 400;
    final items = value.value;
    final canPlay = items != null && items.isNotEmpty;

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
    final header = AppleDetailHeader(
      art: CoverArt(path: firstCover, icon: Icons.auto_awesome_rounded),
      title: playlist.name,
      meta: items == null
          ? null
          : items.isEmpty
          ? 'No matching songs'
          : '${songCountLabel(items.length)} · ${formatDuration(items.fold(Duration.zero, (a, t) => a + t.duration))}',
      canPlay: canPlay,
      onPlay: () => play(shuffle: false),
      onShuffle: () => play(shuffle: true),
    );

    // Header height at rest (cover, title, buttons), to time the app-bar title.
    final headerHeight =
        (MediaQuery.sizeOf(context).width * 0.64).clamp(160.0, 320.0) + 140;

    return Scaffold(
      appBar: AppBar(
        // Fades in once the header's own title has scrolled away.
        title: AnimatedOpacity(
          opacity: _showTitle ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: Text(
            playlist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        actions: [
          if (!playlist.isBuiltIn)
            PopupMenuButton<_SmartAction>(
              tooltip: 'More',
              icon: const Icon(Icons.more_vert),
              onSelected: (action) => _onAction(action, playlist),
              itemBuilder: (_) => const [
                PopupMenuItem(value: _SmartAction.edit, child: Text('Edit')),
                PopupMenuItem(
                  value: _SmartAction.delete,
                  child: Text('Delete playlist'),
                ),
              ],
            ),
        ],
      ),
      // The mini player stays reachable here, as on the playlist page. It is
      // given its own height: MiniPlayer fills whatever height it is offered.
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
            if (list.isEmpty) {
              return ListView(
                children: [
                  header,
                  SizedBox(
                    height: 280,
                    child: MessageView(
                      icon: Icons.auto_awesome_rounded,
                      title: 'No songs match',
                      message: playlist.rules.isEmpty
                          ? 'The library is empty.'
                          : 'Change the rules to add songs.',
                    ),
                  ),
                ],
              );
            }
            return ListView.builder(
              padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
              itemCount: list.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) return header;
                final i = index - 1;
                final track = list[i];
                return TrackTile(
                  track: track,
                  staggerIndex: i,
                  isCurrent: track.id == current,
                  download: downloads[track.fileId],
                  onTap: () => ref
                      .read(playerServiceProvider)
                      .playQueue(list, startIndex: i),
                  onMore: () => showTrackActions(context, ref, track),
                  trailing: wide
                      ? Text(
                          formatDuration(track.duration),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: muted,
                            fontFeatures: tabularFigures,
                          ),
                        )
                      : null,
                );
              },
            );
          },
        ),
      ),
    );
  }
}
