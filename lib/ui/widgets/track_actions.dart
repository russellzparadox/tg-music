import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../screens/group_detail_screen.dart';
import '../util/errors.dart';
import 'cover_art.dart';

/// Bottom sheet with per-track actions (long-press or the more button).
Future<void> showTrackActions(
    BuildContext context, WidgetRef ref, Track track) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.of(context);

  void notify(String text) => messenger?.showSnackBar(SnackBar(content: Text(text)));

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetContext) {
      void close() => Navigator.of(sheetContext).pop();

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: CoverArt(path: track.coverPath, size: 48),
            title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.queue_play_next),
            title: const Text('Play next'),
            onTap: () {
              close();
              ref.read(playerServiceProvider).playNext(track);
              notify('Will play next');
            },
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: const Text('Add to queue'),
            onTap: () {
              close();
              ref.read(playerServiceProvider).addToQueue(track);
              notify('Added to queue');
            },
          ),
          ListTile(
            leading: Icon(track.favorite ? Icons.favorite : Icons.favorite_border),
            title: Text(track.favorite ? 'Remove from favorites' : 'Add to favorites'),
            onTap: () async {
              close();
              try {
                await ref
                    .read(repositoryProvider)
                    .setFavorite(track.id, !track.favorite);
              } catch (e) {
                notify(friendlyError(e));
              }
            },
          ),
          ListTile(
            leading: Icon(track.isDownloaded
                ? Icons.download_done_outlined
                : Icons.download_outlined),
            title: Text(track.isDownloaded ? 'Downloaded' : 'Download'),
            enabled: !track.isDownloaded,
            onTap: () async {
              close();
              notify('Downloading ${track.title}…');
              try {
                await ref.read(downloadServiceProvider).ensureLocal(track);
                notify('Downloaded ${track.title}');
              } catch (e) {
                notify(friendlyError(e));
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: const Text('Go to artist'),
            onTap: () {
              close();
              navigator.push(MaterialPageRoute<void>(
                builder: (_) => GroupDetailScreen(
                  field: GroupField.artist,
                  groupKey: track.artist,
                  label: track.artist,
                ),
              ));
            },
          ),
          ListTile(
            leading: const Icon(Icons.album_outlined),
            title: const Text('Go to album'),
            onTap: () {
              close();
              navigator.push(MaterialPageRoute<void>(
                builder: (_) => GroupDetailScreen(
                  field: GroupField.album,
                  groupKey: track.album,
                  label: track.album,
                ),
              ));
            },
          ),
          const SizedBox(height: 8),
        ],
      );
    },
  );
}
