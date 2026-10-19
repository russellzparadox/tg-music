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
      action: FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
    );
  }
}

/// A row of YouTube Music items under a section title (home feed, artist
/// shelves). Songs in the row play as a queue; albums, artists and playlists
/// open their page.
class YtShelfRow extends ConsumerWidget {
  const YtShelfRow({super.key, required this.title, required this.items});

  final String title;
  final List<YtItem> items;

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
            itemBuilder: (context, i) => YtItemCard(
              item: items[i],
              onTap: () => openYtItem(context, ref, items, i),
            ),
          ),
        ),
      ],
    );
  }
}

/// One item as a card: square cover, a title and a subtitle line.
class YtItemCard extends StatelessWidget {
  const YtItemCard({super.key, required this.item, required this.onTap});

  final YtItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle, cover) = ytItemLabels(item);
    final theme = Theme.of(context);
    return SizedBox(
      width: 140,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Corners.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CoverArt(url: cover, size: 140, radius: Corners.lg),
            const SizedBox(height: 8),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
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
  int index,
) {
  final item = items[index];
  switch (item) {
    case YtSong():
      final songs = [
        for (final i in items)
          if (i is YtSong) Track.fromYtSong(i),
      ];
      final start = items.take(index).whereType<YtSong>().length;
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
  Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// Track rows for YouTube songs: taps play the list, long press and the more
/// button open the YouTube actions.
class YtSongRow extends ConsumerWidget {
  const YtSongRow({
    super.key,
    required this.tracks,
    required this.index,
  });

  final List<Track> tracks;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = tracks[index];
    final current = ref.watch(currentTrackIdProvider);
    return TrackTile(
      track: track,
      isCurrent: track.id == current,
      download: ytDownloadFor(ref, track),
      onTap: () => ref
          .read(playerServiceProvider)
          .playQueue(tracks, startIndex: index),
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
