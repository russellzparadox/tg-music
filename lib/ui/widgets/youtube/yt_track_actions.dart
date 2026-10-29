import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../state/favorite_providers.dart';
import '../../../state/providers.dart';
import '../../../share/share_sheet.dart';
import '../../../state/youtube_providers.dart';
import '../../theme/apple_style.dart';
import '../../util/errors.dart';
import '../add_to_playlist_sheet.dart';
import '../cover_art.dart';
import '../glass/glass_sheet.dart';
import '../player/apple_player.dart';
import '../sheet_dismiss.dart';

/// Link shared for a YouTube Music song.
String ytShareLink(String videoId) =>
    'https://music.youtube.com/watch?v=$videoId';

/// Actions for a YouTube Music song: Play next, Add to queue, Start radio,
/// Like, Add to library, Add to playlist, Download and Share link. Used for
/// every youtube track, stored or not. Storing happens only where the action
/// needs a library row.
Future<void> showYtTrackActions(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  bool onArt = false,
}) {
  final glass = onArt && context.isApple;
  final messenger = ScaffoldMessenger.maybeOf(context);

  void notify(String text) => messenger?.showSnackBar(
    SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
  );

  return showAppSheet<void>(
    context: context,
    showDragHandle: !context.isApple,
    useSafeArea: true,
    backgroundColor: context.isApple ? Colors.transparent : null,
    builder: (sheetContext) {
      void close() => Navigator.of(sheetContext).pop();
      final yt = ref.read(ytPlaybackProvider);
      final player = ref.read(playerServiceProvider);
      final liked =
          ref.read(favoriteOverridesProvider)[track.id] ?? track.favorite;

      final content = SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: CoverArt(
                path: track.coverPath,
                url: track.coverUrl,
                size: 48,
              ),
              title: Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.queue_play_next),
              title: const Text('Play next'),
              onTap: () {
                close();
                player.playNext(track);
                notify('Will play next');
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add),
              title: const Text('Add to queue'),
              onTap: () {
                close();
                player.addToQueue(track);
                notify('Added to queue');
              },
            ),
            ListTile(
              leading: const Icon(Icons.radio_rounded),
              title: const Text('Start radio'),
              subtitle: const Text('Plays this song, then similar songs'),
              onTap: () {
                close();
                notify('Starting radio…');
                ref
                    .read(ytRadioProvider)
                    .startRadio(track)
                    .then(
                      (_) {},
                      onError: (Object e) => notify(friendlyError(e)),
                    );
              },
            ),
            ListTile(
              leading: Icon(liked ? Icons.favorite : Icons.favorite_border),
              title: Text(liked ? 'Remove from favorites' : 'Add to favorites'),
              onTap: () async {
                close();
                final err = await toggleFavoriteWidget(ref, track);
                if (err != null) notify(friendlyError(err));
              },
            ),
            ListTile(
              leading: const Icon(Icons.library_add_outlined),
              title: const Text('Add to library'),
              subtitle: const Text('Keeps the song in your library'),
              onTap: () async {
                close();
                try {
                  await yt.storeInLibrary(track);
                  notify('Added to library');
                } catch (e) {
                  notify(friendlyError(e));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add_check_rounded),
              title: const Text('Add to playlist'),
              onTap: () async {
                close();
                try {
                  await yt.storeInLibrary(track);
                } catch (e) {
                  notify(friendlyError(e));
                  return;
                }
                if (context.mounted) {
                  unawaited(
                    showAddToPlaylistSheet(context, ref, [track], onArt: glass),
                  );
                }
              },
            ),
            ListTile(
              leading: Icon(
                track.isDownloaded
                    ? Icons.download_done_outlined
                    : Icons.download_outlined,
              ),
              title: Text(track.isDownloaded ? 'Downloaded' : 'Download'),
              enabled: !track.isDownloaded,
              onTap: () {
                close();
                notify('Downloading ${track.title}…');
                yt
                    .download(track)
                    .then(
                      (_) => notify('Downloaded ${track.title}'),
                      onError: (Object e) => notify(friendlyError(e)),
                    );
              },
            ),
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('Share'),
              onTap: () {
                close();
                if (context.mounted) {
                  unawaited(showShareSheet(context, ref, track));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.link_rounded),
              title: const Text('Copy link'),
              subtitle: Text(ytShareLink(track.youtubeVideoId)),
              onTap: () async {
                close();
                await Clipboard.setData(
                  ClipboardData(text: ytShareLink(track.youtubeVideoId)),
                );
                notify('Link copied');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
      if (glass) return AppleGlassSheet(child: content);
      return GlassSheetSurface(child: content);
    },
  );
}
