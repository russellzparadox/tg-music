import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../state/providers.dart';
import '../../../state/youtube_providers.dart';
import '../../../youtube/models.dart';
import '../../theme/apple_style.dart';
import '../../util/format.dart';
import '../../widgets/apple_list.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/home_carousel.dart';
import '../../widgets/youtube/yt_widgets.dart';

/// Album page: header with Play and Shuffle, then the album's songs.
class YtAlbumScreen extends ConsumerWidget {
  const YtAlbumScreen({super.key, required this.browseId, required this.title});

  final String browseId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ytAlbumProvider(browseId));
    return _YtPageScaffold(
      title: title,
      async: async,
      onRetry: () => ref.invalidate(ytAlbumProvider(browseId)),
      builder: (page) {
        final tracks = [for (final s in page.songs) Track.fromYtSong(s)];
        final artists = page.album.artists.map((a) => a.name).join(', ');
        return _YtTrackPage(
          header: _header(
            ref,
            tracks: tracks,
            art: page.album.thumbnail,
            icon: Icons.album_outlined,
            title: page.album.title,
            subtitle: artists.isEmpty ? null : artists,
            year: page.album.year,
          ),
          tracks: tracks,
        );
      },
    );
  }
}

/// Artist page: header, then each shelf (top songs as rows, albums and singles
/// as carousels).
class YtArtistScreen extends ConsumerWidget {
  const YtArtistScreen({super.key, required this.browseId, required this.name});

  final String browseId;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ytArtistProvider(browseId));
    return _YtPageScaffold(
      title: name,
      async: async,
      onRetry: () => ref.invalidate(ytArtistProvider(browseId)),
      builder: (page) {
        final firstSongs = page.shelves
            .where((s) => s.items.whereType<YtSong>().isNotEmpty)
            .firstOrNull;
        final playable = [
          for (final i in firstSongs?.items ?? const <YtItem>[])
            if (i is YtSong) Track.fromYtSong(i),
        ];
        final children = <Widget>[
          _header(
            ref,
            tracks: playable,
            art: page.artist.thumbnail,
            icon: Icons.person_outline,
            title: page.artist.name,
            subtitle: page.artist.subtitle,
          ),
          for (final shelf in page.shelves) ...[
            if (shelf.items.whereType<YtSong>().isNotEmpty)
              ..._songRows(shelf)
            else
              YtShelfRow(title: shelf.title, items: shelf.items),
            const SizedBox(height: 16),
          ],
        ];
        return ListView(
          padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
          children: children,
        );
      },
    );
  }

  List<Widget> _songRows(YtShelf shelf) {
    final songs = [
      for (final i in shelf.items)
        if (i is YtSong) Track.fromYtSong(i),
    ];
    return [
      HomeSectionHeader(title: shelf.title),
      for (var i = 0; i < songs.length; i++)
        YtSongRow(tracks: songs, index: i),
    ];
  }
}

/// Playlist page: header with Play and Shuffle, then the songs.
class YtPlaylistScreen extends ConsumerWidget {
  const YtPlaylistScreen({
    super.key,
    required this.playlistId,
    required this.title,
  });

  final String playlistId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ytPlaylistProvider(playlistId));
    return _YtPageScaffold(
      title: title,
      async: async,
      onRetry: () => ref.invalidate(ytPlaylistProvider(playlistId)),
      builder: (page) {
        final tracks = [for (final s in page.songs) Track.fromYtSong(s)];
        return _YtTrackPage(
          header: _header(
            ref,
            tracks: tracks,
            art: page.playlist.thumbnail,
            icon: Icons.queue_music_rounded,
            title: page.playlist.title,
            subtitle: page.playlist.author,
          ),
          tracks: tracks,
        );
      },
    );
  }
}

/// The album-style header shared by the three pages (AppleDetailHeader is the
/// layout of the Telegram playlists in every style).
Widget _header(
  WidgetRef ref, {
  required List<Track> tracks,
  required String? art,
  required IconData icon,
  required String title,
  String? subtitle,
  String? year,
}) {
  final total = tracks.fold(Duration.zero, (a, t) => a + t.duration);
  final meta = tracks.isEmpty
      ? null
      : [
          songCountLabel(tracks.length),
          if (total > Duration.zero) formatDuration(total),
          ?year,
        ].join(' · ');
  return AppleDetailHeader(
    art: CoverArt(url: art, icon: icon),
    title: title,
    subtitle: subtitle,
    meta: meta,
    canPlay: tracks.isNotEmpty,
    onPlay: () => ref.read(playerServiceProvider).playQueue(tracks),
    onShuffle: () {
      if (tracks.isEmpty) return;
      final player = ref.read(playerServiceProvider);
      player.setShuffle(true);
      player.playQueue(tracks, startIndex: Random().nextInt(tracks.length));
    },
  );
}

/// Header plus a list of song rows.
class _YtTrackPage extends StatelessWidget {
  const _YtTrackPage({required this.header, required this.tracks});

  final Widget header;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
      itemCount: tracks.length + 1,
      itemBuilder: (_, i) => i == 0
          ? header
          : YtSongRow(tracks: tracks, index: i - 1),
    );
  }
}

/// Shared frame of the three pages: app bar, loading, friendly error and the
/// page body.
class _YtPageScaffold<T> extends StatelessWidget {
  const _YtPageScaffold({
    required this.title,
    required this.async,
    required this.onRetry,
    required this.builder,
  });

  final String title;
  final AsyncValue<T> async;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(child: YtErrorView(onRetry: onRetry)),
        data: builder,
      ),
    );
  }
}
