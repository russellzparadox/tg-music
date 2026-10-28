import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../state/providers.dart';
import '../../../state/ui_providers.dart';
import '../../../telegram/download_service.dart';
import '../../../youtube/models.dart';
import '../../screens/youtube/yt_detail_screens.dart';
import '../../theme/expressive_shapes.dart';
import '../cover_art.dart';
import '../glass/glass_motion.dart';
import '../../theme/apple_style.dart';
import '../home_carousel.dart';
import '../message_view.dart';
import '../track_tile.dart';
import 'yt_track_actions.dart';

/// The friendly failure state of every YouTube Music list. [onRetry] refetches.
class YtErrorView extends StatelessWidget {
  const YtErrorView({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return MessageView(
      icon: Icons.cloud_off_rounded,
      title: "YouTube Music couldn't load",
      message: 'Check your connection and try again.',
      action: FilledButton.tonal(
        onPressed: onRetry,
        child: const Text('Retry'),
      ),
    );
  }
}

/// Label of an item that cannot be opened while offline.
const ytNotOfflineLabel = 'Not available offline';

/// Shown above a list while the cached copy is on screen.
class YtOfflineNote extends StatelessWidget {
  const YtOfflineNote({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Offline: showing saved music',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of YouTube Music items under a section title (home feed, artist
/// shelves). Songs in the row play as a queue; albums, artists and playlists
/// open their page. [playable] says which items work offline (default all);
/// the others are dimmed and cannot be opened.
class YtShelfRow extends ConsumerWidget {
  const YtShelfRow({
    super.key,
    required this.title,
    required this.items,
    this.playable,
  });

  final String title;
  final List<YtItem> items;
  final bool Function(YtItem item)? playable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeSectionHeader(title: title),
        SizedBox(
          height: homeCarouselHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) {
              final ok = playable?.call(items[i]) ?? true;
              return YtItemCard(
                item: items[i],
                enabled: ok,
                onTap: () =>
                    openYtItem(context, ref, items, i, playable: playable),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One item as a card: square cover, a title and a subtitle line. A disabled
/// card is dimmed and says [ytNotOfflineLabel] in place of its subtitle.
class YtItemCard extends StatelessWidget {
  const YtItemCard({
    super.key,
    required this.item,
    required this.onTap,
    this.enabled = true,
  });

  final YtItem item;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle, cover) = ytItemLabels(item);
    final theme = Theme.of(context);
    final shownSubtitle = enabled ? subtitle : ytNotOfflineLabel;
    // Only the cover and title dim; the label keeps full contrast.
    Widget dim(Widget child) =>
        enabled ? child : Opacity(opacity: 0.4, child: child);
    final card = SizedBox(
      width: 140,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(Corners.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            dim(
              CoverArt(
                url: cover,
                size: 140,
                radius: item is YtArtist ? 70 : Corners.lg,
                icon: switch (item) {
                  YtAlbum() => Icons.album_outlined,
                  YtPlaylist() => Icons.queue_music_rounded,
                  YtArtist() => Icons.person_outline,
                  _ => Icons.music_note,
                },
              ),
            ),
            const SizedBox(height: 8),
            dim(
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            if (shownSubtitle.isNotEmpty)
              Text(
                shownSubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
    final labelled = Semantics(
      button: true,
      enabled: enabled,
      label: shownSubtitle.isEmpty ? title : '$title, $shownSubtitle',
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: card,
    );
    return context.isApple && enabled ? Pressable(child: labelled) : labelled;
  }
}

/// Title, subtitle and cover URL of any YouTube item.
(String, String, String?) ytItemLabels(YtItem item) => switch (item) {
  YtSong s => (s.title, s.artistLine, s.thumbnail),
  YtAlbum a => (
    a.title,
    [
      'Album',
      a.artists.map((r) => r.name).join(', '),
    ].where((e) => e.isNotEmpty).join(' · '),
    a.thumbnail,
  ),
  YtArtist a => (a.name, a.subtitle ?? 'Artist', a.thumbnail),
  YtPlaylist p => (
    p.title,
    [
      if (p.author != null && p.author!.isNotEmpty) p.author!,
      if (p.songCount != null) '${p.songCount} songs',
    ].join(' · '),
    p.thumbnail,
  ),
};

/// Plays or opens [items] at [index]: songs play as a queue of the songs in
/// [items]; albums, artists and playlists open their page.
void openYtItem(
  BuildContext context,
  WidgetRef ref,
  List<YtItem> items,
  int index, {
  bool Function(YtItem item)? playable,
}) {
  final item = items[index];
  bool ok(YtItem i) => playable?.call(i) ?? true;
  switch (item) {
    case YtSong():
      if (!ok(item)) return;
      // Only the songs that can play are queued, so the queue never stops on
      // a song that is not available.
      final songs = [
        for (final i in items)
          if (i is YtSong && ok(i)) Track.fromYtSong(i),
      ];
      final start = items.take(index).whereType<YtSong>().where(ok).length;
      unawaited(
        ref.read(playerServiceProvider).playQueue(songs, startIndex: start),
      );
    case YtAlbum():
      openYtPage(
        context,
        YtAlbumScreen(browseId: item.browseId, title: item.title),
      );
    case YtArtist():
      openYtPage(
        context,
        YtArtistScreen(browseId: item.browseId, name: item.name),
      );
    case YtPlaylist():
      openYtPage(
        context,
        YtPlaylistScreen(playlistId: item.playlistId, title: item.title),
      );
  }
}

/// Opens a YouTube page. Kept as one function so every list uses the same
/// navigation.
void openYtPage(BuildContext context, Widget page) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// Track rows for YouTube songs: taps play the list, long press and the more
/// button open the YouTube actions.
class YtSongRow extends ConsumerWidget {
  const YtSongRow({
    super.key,
    required this.tracks,
    required this.index,
    this.playable,
  });

  final List<Track> tracks;
  final int index;

  /// Which songs can play now (offline: the saved ones). Null means all. The
  /// others are dimmed, cannot be tapped and say [ytNotOfflineLabel]. A tap
  /// queues only the playable songs.
  final bool Function(Track track)? playable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = tracks[index];
    final current = ref.watch(currentTrackIdProvider);
    final enabled = playable?.call(track) ?? true;
    if (!enabled) {
      final theme = Theme.of(context);
      return TrackTile(
        track: track,
        unavailable: true,
        trailing: Text(
          ytNotOfflineLabel,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return TrackTile(
      track: track,
      isCurrent: track.id == current,
      download: ytDownloadFor(ref, track),
      onTap: () {
        final queue = [
          for (final t in tracks)
            if (playable?.call(t) ?? true) t,
        ];
        final start = queue.indexWhere((t) => t.id == track.id);
        unawaited(
          ref
              .read(playerServiceProvider)
              .playQueue(queue, startIndex: start < 0 ? 0 : start),
        );
      },
      onLongPress: () => showYtTrackActions(context, ref, track),
      onMore: () => showYtTrackActions(context, ref, track),
    );
  }
}

/// Live download progress of a row: by file id for Telegram songs, by track
/// id for YouTube songs (their file id is 0).
DownloadProgress? ytDownloadFor(WidgetRef ref, Track track) {
  if (!track.isYoutube) return ref.watch(downloadsByFileProvider)[track.fileId];
  return ref.watch(ytDownloadsByTrackProvider)[track.id];
}

/// Whether [item] can be used right now. Online, everything can. Offline, only
/// songs that are saved or cached ([offlineIds] are their video ids) can; the
/// album, artist and playlist pages need the network.
bool ytItemPlayable(
  YtItem item, {
  required bool online,
  required Set<String> offlineIds,
}) {
  if (online) return true;
  return item is YtSong && offlineIds.contains(item.videoId);
}

/// The same rule for a track row (YouTube songs only; others always play).
bool ytTrackPlayable(
  Track track, {
  required bool online,
  required Set<String> offlineIds,
}) {
  if (online || !track.isYoutube) return true;
  return offlineIds.contains(track.id.substring(Track.youtubePrefix.length));
}
