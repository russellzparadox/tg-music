import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../metadata/meta_editor_screen.dart';
import '../../share/share_sheet.dart';
import '../../state/favorite_providers.dart';
import '../../state/providers.dart';
import '../../state/recycle_bin_providers.dart';
import '../../state/sources_providers.dart';
import '../../telegram/telegram_link_service.dart';
import '../screens/lyrics_screen.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_route.dart';
import '../util/errors.dart';
import '../util/group_navigation.dart';
import 'add_to_playlist_sheet.dart';
import 'cover_art.dart';
import 'export_actions.dart';
import 'glass/glass_sheet.dart';
import 'message_text.dart';
import 'player/apple_player.dart';
import 'recycle_bin_actions.dart';
import 'sheet_dismiss.dart';
import 'youtube/yt_track_actions.dart';

/// Bottom sheet with per-track actions (long-press or the more button).
///
/// [onArt] (Apple style, opened from Now Playing) draws the sheet as Liquid
/// Glass over the art background instead of a solid sheet.
///
/// [onRemove] is set when the track is opened from a playlist: it adds a
/// "Remove from playlist" row, the non-gesture route to what swiping does.
Future<void> showTrackActions(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  bool onArt = false,
  VoidCallback? onRemove,
}) {
  // YouTube songs have their own actions (radio, library, download, link).
  if (track.isYoutube) {
    return showYtTrackActions(context, ref, track, onArt: onArt);
  }
  final glass = onArt && context.isApple;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.of(context);

  void notify(String text) => messenger?.showSnackBar(
    SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
  );

  return showAppSheet<void>(
    context: context,
    // Apple style: the sheet is Liquid Glass (dark over art from Now Playing,
    // theme-adaptive in the library), drawing its own grabber.
    showDragHandle: !context.isApple,
    useSafeArea: true,
    backgroundColor: context.isApple ? Colors.transparent : null,
    builder: (sheetContext) {
      void close() => Navigator.of(sheetContext).pop();

      // Scrolls on short screens: the sheet has ten rows at 360 dp with large text.
      final content = SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: CoverArt(
                path: track.coverPath,
                trackId: track.id,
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
            // The three most used actions as one row of large tonal tiles.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _QuickAction(
                      icon: Icons.queue_play_next,
                      label: 'Play next',
                      onPressed: () {
                        close();
                        ref.read(playerServiceProvider).playNext(track);
                        notify('Will play next');
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _QuickAction(
                      icon: Icons.playlist_add,
                      label: 'Add to queue',
                      onPressed: () {
                        close();
                        ref.read(playerServiceProvider).addToQueue(track);
                        notify('Added to queue');
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _QuickAction(
                      icon: Icons.library_add_outlined,
                      label: 'Add to playlist',
                      onPressed: () {
                        close();
                        showAddToPlaylistSheet(context, ref, [
                          track,
                        ], onArt: glass);
                      },
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: Icon(
                (ref.read(favoriteOverridesProvider)[track.id] ??
                        track.favorite)
                    ? Icons.favorite
                    : Icons.favorite_border,
              ),
              title: Text(
                (ref.read(favoriteOverridesProvider)[track.id] ??
                        track.favorite)
                    ? 'Remove from favorites'
                    : 'Add to favorites',
              ),
              onTap: () async {
                close();
                final err = await toggleFavoriteWidget(ref, track);
                if (err != null) notify(friendlyError(err));
              },
            ),
            ListTile(
              leading: Icon(
                track.isDownloaded
                    ? Icons.download_done_outlined
                    : Icons.download_outlined,
              ),
              title: Text(track.isDownloaded ? 'Downloaded' : 'Keep offline'),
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
              leading: const Icon(Icons.share_rounded),
              title: const Text('Share'),
              onTap: () {
                close();
                showShareSheet(context, ref, track);
              },
            ),
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('Export to phone storage'),
              subtitle: track.isDownloaded
                  ? null
                  : const Text('Download songs first'),
              // Only downloaded songs can be exported, as on the group menu.
              enabled: track.isDownloaded,
              onTap: () {
                close();
                exportTracksWithUi(context, ref, [track], label: track.title);
              },
            ),
            ListTile(
              leading: const Icon(Icons.lyrics_outlined),
              title: const Text('Lyrics'),
              onTap: () {
                close();
                navigator.push(lyricsRoute(track));
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit song info'),
              onTap: () {
                close();
                navigator.push(
                  ExpressiveRoute<bool>(
                    builder: (_) => MetaEditorScreen(track: track),
                  ),
                );
              },
            ),
            if (isTelegramChatSong(ref, track))
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: const Text('Show message'),
                onTap: () {
                  close();
                  showMessageTextSheet(context, track);
                },
              ),
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('Go to artist'),
              onTap: () {
                close();
                openArtistOf(navigator, track);
              },
            ),
            ListTile(
              leading: const Icon(Icons.album_outlined),
              title: const Text('Go to album'),
              onTap: () {
                close();
                openAlbumOf(navigator, track);
              },
            ),
            if (isTelegramChatSong(ref, track))
              ListTile(
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('Open in Telegram'),
                onTap: () async {
                  close();
                  final ok = await TelegramLinkService(
                    ref.read(tdClientProvider),
                  ).openInTelegram(track);
                  if (!ok) notify("Couldn't open Telegram");
                },
              ),
            if (onRemove != null)
              ListTile(
                leading: const Icon(Icons.playlist_remove_rounded),
                title: const Text('Remove from playlist'),
                onTap: () {
                  close();
                  onRemove();
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Move to recycle bin'),
              onTap: () {
                close();
                moveToRecycleBin(context, ref, [track]);
              },
            ),
            if (isTelegramChatSong(ref, track) &&
                ref.read(allowChatDeleteProvider))
              ListTile(
                leading: Icon(
                  Icons.delete_forever_rounded,
                  color: Theme.of(sheetContext).colorScheme.error,
                ),
                title: Text(
                  'Delete from Telegram chat',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                ),
                onTap: () {
                  close();
                  deleteFromChatWithUi(context, ref, [track]);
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

/// One tile of the sheet's quick-action row: a tonal button with the icon
/// above a Label Large caption. 72 dp tall; grows at large text scales so the
/// caption (up to two lines) never clips.
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = theme.colorScheme.onSecondaryContainer;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: FilledButton.tonal(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(72),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          backgroundColor: theme.colorScheme.secondaryContainer,
          foregroundColor: fg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(color: fg),
            ),
          ],
        ),
      ),
    );
  }
}

/// True for a song that lives in a Telegram chat while Telegram is on. Only
/// such songs get the chat rows (message, open in Telegram, delete from chat).
bool isTelegramChatSong(WidgetRef ref, Track track) =>
    ref.read(telegramOnProvider) && !track.isDevice && !track.isYoutube;
