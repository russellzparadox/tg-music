import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/playlist_dao.dart';
import '../../state/liked_songs_providers.dart';
import '../../state/playlist_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_route.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/apple_list.dart';
import '../widgets/async_body.dart';
import '../widgets/cover_art.dart';
import '../widgets/message_view.dart';
import '../widgets/oneui_shell.dart';
import '../widgets/playlist_name_dialog.dart';
import 'playlist_detail_screen.dart';

/// Overflow entries on a playlist row.
enum _RowAction { rename, delete }

/// Home tab 4: the user's playlists, plus a "New playlist" row at the top.
class PlaylistsTab extends ConsumerWidget {
  const PlaylistsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    // Virtual Liked songs playlist: pinned first, count from the favorites.
    final likedCount = ref.watch(likedTracksProvider).value?.length;
    final likedRow = _LikedSongsRow(
      count: likedCount,
      onTap: () => Navigator.of(context).push(
        ExpressiveRoute<void>(
          builder: (_) => const PlaylistDetailScreen.liked(),
        ),
      ),
    );
    return AsyncBody<List<Playlist>>(
      value: playlists,
      skeleton: true,
      topInset: context.appleTopInset,
      onRetry: () => ref.invalidate(playlistsProvider),
      builder: (items) {
        if (items.isEmpty) {
          return Column(
            children: [
              SizedBox(height: context.appleTopInset),
              likedRow,
              Expanded(
                child: MessageView(
                  icon: Icons.queue_music_rounded,
                  title: 'No playlists yet',
                  message: 'Create one to group songs your way.',
                  action: FilledButton(
                    onPressed: () => _create(context, ref, items),
                    child: const Text('New playlist'),
                  ),
                ),
              ),
            ],
          );
        }
        return ListView.builder(
          padding: EdgeInsets.only(
            top: context.appleTopInset,
            bottom: 16 + context.appleBottomInset,
          ),
          itemCount: items.length + 2,
          itemBuilder: (context, i) {
            final Widget row;
            if (i == 0) {
              row = likedRow;
            } else if (i == 1) {
              row = _NewPlaylistRow(onTap: () => _create(context, ref, items));
            } else {
              final playlist = items[i - 2];
              row = _PlaylistRow(
                playlist: playlist,
                staggerIndex: i,
                onTap: () => _open(context, playlist),
                onAction: (action) => switch (action) {
                  _RowAction.rename => _rename(context, ref, playlist, items),
                  _RowAction.delete => _delete(context, ref, playlist),
                },
              );
            }
            return oneUiCardRow(
              context,
              index: i,
              count: items.length + 2,
              child: row,
            );
          },
        );
      },
    );
  }

  Future<void> _create(
    BuildContext context,
    WidgetRef ref,
    List<Playlist> existing,
  ) async {
    final name = await showPlaylistNameDialog(
      context,
      takenNames: existing.map((p) => p.name),
    );
    if (name == null || !context.mounted) return;
    try {
      await ref.read(playlistDaoProvider).create(name);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  void _open(BuildContext context, Playlist playlist) {
    Navigator.of(context).push(
      ExpressiveRoute<void>(
        builder: (_) =>
            PlaylistDetailScreen(playlistId: playlist.id, name: playlist.name),
      ),
    );
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
    List<Playlist> all,
  ) async {
    final name = await showPlaylistNameDialog(
      context,
      initialName: playlist.name,
      takenNames: all.where((p) => p.id != playlist.id).map((p) => p.name),
    );
    if (name == null || name == playlist.name || !context.mounted) return;
    await ref.read(playlistDaoProvider).rename(playlist.id, name);
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final ok = await confirmDeletePlaylist(context, playlist.name);
    if (!ok) return;
    await ref.read(playlistDaoProvider).delete(playlist.id);
  }
}

/// The virtual Liked songs playlist: a heart on a tonal tile, song count.
/// Opens the read-only detail screen. Has no menu and no playlist row.
class _LikedSongsRow extends StatelessWidget {
  const _LikedSongsRow({required this.count, required this.onTap});

  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = context.apple;
    if (t != null) {
      return AppleListRow(
        leading: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppleTokens.artRadius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [t.accent, t.accent.withValues(alpha: 0.7)],
            ),
          ),
          child: const Icon(Icons.favorite_rounded, color: Colors.white),
        ),
        title: 'Liked songs',
        subtitle: count == null ? null : songCountLabel(count!),
        trailing: const AppleChevron(),
        onTap: onTap,
      );
    }
    return ListTile(
      minTileHeight: 72,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(Corners.l),
        ),
        child: Icon(Icons.favorite_rounded, color: scheme.onSecondaryContainer),
      ),
      title: const Text('Liked songs'),
      subtitle: count == null ? null : Text(songCountLabel(count!)),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

/// Leading row that opens the name dialog.
class _NewPlaylistRow extends StatelessWidget {
  const _NewPlaylistRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = context.apple;
    if (t != null) {
      return AppleListRow(
        leading: DecoratedBox(
          decoration: BoxDecoration(
            color: t.fill,
            borderRadius: BorderRadius.circular(AppleTokens.artRadius),
          ),
          child: Icon(Icons.add_rounded, color: t.accent, size: 28),
        ),
        title: 'New playlist',
        titleColor: t.accent,
        onTap: onTap,
      );
    }
    return ListTile(
      minTileHeight: 72,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(Corners.l),
        ),
        child: Icon(Icons.add_rounded, color: scheme.onPrimaryContainer),
      ),
      title: const Text('New playlist'),
      onTap: onTap,
    );
  }
}

/// One playlist: mosaic cover, name, song count and a More menu.
class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({
    required this.playlist,
    this.staggerIndex,
    required this.onTap,
    required this.onAction,
  });

  final Playlist playlist;
  final int? staggerIndex;
  final VoidCallback onTap;
  final ValueChanged<_RowAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final menu = PopupMenuButton<_RowAction>(
      tooltip: 'More',
      icon: Icon(
        context.isApple ? Icons.more_horiz_rounded : Icons.more_vert,
        color: context.apple?.label,
      ),
      onSelected: onAction,
      itemBuilder: (_) => const [
        PopupMenuItem(value: _RowAction.rename, child: Text('Rename')),
        PopupMenuItem(value: _RowAction.delete, child: Text('Delete')),
      ],
    );
    if (context.isApple) {
      return AppleListRow(
        leading: _Mosaic(paths: playlist.coverPaths),
        title: playlist.name,
        subtitle: songCountLabel(playlist.trackCount),
        trailing: menu,
        staggerIndex: staggerIndex,
        staggerId: 'playlist-${playlist.id}',
        onTap: onTap,
      );
    }
    return ListTile(
      minTileHeight: 72,
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      leading: _Mosaic(paths: playlist.coverPaths),
      title: Text(
        playlist.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleMedium,
      ),
      subtitle: Text(songCountLabel(playlist.trackCount)),
      trailing: menu,
      onTap: onTap,
    );
  }
}

/// 52 dp rounded tile: a 2x2 mosaic of up to four covers, or a music icon.
class _Mosaic extends StatelessWidget {
  const _Mosaic({required this.paths});

  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final apple = context.isApple;
    final size = apple ? 48.0 : 52.0;
    final cell = size / 2;
    final radius = apple ? AppleTokens.artRadius : Corners.l;

    if (paths.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Icon(
          Icons.queue_music_rounded,
          color: scheme.onSecondaryContainer,
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: GridView.count(
          padding: EdgeInsets.zero,
          crossAxisCount: 2,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 0,
          crossAxisSpacing: 0,
          children: [
            for (var i = 0; i < 4; i++)
              i < paths.length
                  ? CoverArt(path: paths[i], size: cell, radius: 0)
                  : ColoredBox(color: scheme.surfaceContainerHighest),
          ],
        ),
      ),
    );
  }
}
