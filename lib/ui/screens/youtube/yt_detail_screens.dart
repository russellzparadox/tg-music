import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../state/network_providers.dart';
import '../../../state/providers.dart';
import '../../../state/yt_account_providers.dart';
import '../../../state/youtube_providers.dart';
import '../../../youtube/models.dart';
import '../../theme/apple_style.dart';
import '../../util/format.dart';
import '../../widgets/apple_list.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/home_carousel.dart';
import '../../widgets/list_skeleton.dart';
import '../../widgets/youtube/yt_widgets.dart';
import 'yt_status_views.dart';

/// Album page: header with Play and Shuffle, then the album's songs.
class YtAlbumScreen extends ConsumerWidget {
  const YtAlbumScreen({super.key, required this.browseId, required this.title});

  final String browseId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ytAlbumProvider(browseId));
    final rule = _playRule(ref);
    return _YtPageScaffold(
      title: title,
      async: async,
      onRetry: () => ref.invalidate(ytAlbumProvider(browseId)),
      builder: (page) {
        final tracks = [for (final s in page.songs) Track.fromYtSong(s)];
        final artists = page.album.artists.map((a) => a.name).join(', ');
        // Tapping the artist line opens the first artist's page.
        final artist = page.album.artists.firstOrNull;
        final artistId = artist?.browseId;
        return _YtTrackPage(
          header: _header(
            ref,
            tracks: tracks,
            playable: rule.track,
            art: page.album.thumbnail,
            icon: Icons.album_outlined,
            title: page.album.title,
            subtitle: artists.isEmpty ? null : artists,
            year: page.album.year,
            onSubtitleTap: artist == null || artistId == null
                ? null
                : () => openYtPage(
                    context,
                    YtArtistScreen(browseId: artistId, name: artist.name),
                  ),
          ),
          tracks: tracks,
          playable: rule.track,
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
    final rule = _playRule(ref);
    return _YtPageScaffold(
      title: name,
      async: async,
      onRetry: () => ref.invalidate(ytArtistProvider(browseId)),
      builder: (page) {
        final firstSongs = page.shelves
            .where((s) => s.items.whereType<YtSong>().isNotEmpty)
            .firstOrNull;
        final topSongs = [
          for (final i in firstSongs?.items ?? const <YtItem>[])
            if (i is YtSong) Track.fromYtSong(i),
        ];
        final children = <Widget>[
          _header(
            ref,
            tracks: topSongs,
            playable: rule.track,
            art: page.artist.thumbnail,
            icon: Icons.person_outline,
            title: page.artist.name,
            subtitle: page.artist.subtitle,
            showMeta: false,
            circle: true,
          ),
          for (final shelf in page.shelves) ...[
            if (shelf.items.whereType<YtSong>().isNotEmpty)
              ..._songRows(shelf, rule)
            else
              YtShelfRow(
                title: shelf.title,
                items: shelf.items,
                playable: rule.item,
              ),
            const SizedBox(height: 16),
          ],
        ];
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
          children: children,
        );
      },
    );
  }

  List<Widget> _songRows(YtShelf shelf, _PlayRule rule) {
    final songs = [
      for (final i in shelf.items)
        if (i is YtSong) Track.fromYtSong(i),
    ];
    return [
      HomeSectionHeader(title: shelf.title),
      for (var i = 0; i < songs.length; i++)
        YtSongRow(tracks: songs, index: i, playable: rule.track),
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
    final rule = _playRule(ref);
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
            playable: rule.track,
            art: page.playlist.thumbnail,
            icon: Icons.queue_music_rounded,
            title: page.playlist.title,
            subtitle: page.playlist.author,
          ),
          tracks: tracks,
          playable: rule.track,
        );
      },
    );
  }
}

/// The offline rule of the pages: online everything plays; offline only the
/// saved or cached songs do.
class _PlayRule {
  const _PlayRule({required this.online, required this.offlineIds});

  final bool online;
  final Set<String> offlineIds;

  bool track(Track t) =>
      ytTrackPlayable(t, online: online, offlineIds: offlineIds);

  bool item(YtItem i) =>
      ytItemPlayable(i, online: online, offlineIds: offlineIds);
}

/// Reads the offline rule for a page (call from a build method).
_PlayRule _playRule(WidgetRef ref) => _PlayRule(
  online: ref.watch(networkOnlineProvider),
  offlineIds: ref.watch(ytOfflineIdsProvider).value ?? const <String>{},
);

/// The album-style header shared by the three pages (AppleDetailHeader is the
/// layout of the Telegram playlists in every style). Play and Shuffle use only
/// the songs [playable] allows, so offline they never queue unavailable ones.
Widget _header(
  WidgetRef ref, {
  required List<Track> tracks,
  required bool Function(Track) playable,
  required String? art,
  required IconData icon,
  required String title,
  String? subtitle,
  String? year,
  bool showMeta = true,
  bool circle = false,
  VoidCallback? onSubtitleTap,
}) {
  final total = tracks.fold(Duration.zero, (a, t) => a + t.duration);
  final meta = tracks.isEmpty || !showMeta
      ? null
      : [
          songCountLabel(tracks.length),
          if (total > Duration.zero) formatDuration(total),
          ?year,
        ].join(' · ');
  final playableTracks = tracks.where(playable).toList();
  return AppleDetailHeader(
    art: CoverArt(url: art, icon: icon),
    title: title,
    subtitle: subtitle,
    onSubtitleTap: onSubtitleTap,
    circularArt: circle,
    meta: meta,
    canPlay: playableTracks.isNotEmpty,
    onPlay: () => ref.read(playerServiceProvider).playQueue(playableTracks),
    onShuffle: () {
      if (playableTracks.isEmpty) return;
      final player = ref.read(playerServiceProvider);
      player.setShuffle(true);
      player.playQueue(
        playableTracks,
        startIndex: Random().nextInt(playableTracks.length),
      );
    },
  );
}

/// Header plus a list of song rows.
class _YtTrackPage extends StatelessWidget {
  const _YtTrackPage({
    required this.header,
    required this.tracks,
    required this.playable,
  });

  final Widget header;
  final List<Track> tracks;
  final bool Function(Track) playable;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
      itemCount: tracks.length + 1,
      itemBuilder: (_, i) => i == 0
          ? header
          : YtSongRow(tracks: tracks, index: i - 1, playable: playable),
    );
  }
}

/// Shared frame of the three pages: app bar, loading, friendly error and the
/// page body. The error names the real reason, as Home and Search do.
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
        loading: () => const ListSkeleton(),
        error: (e, _) => Center(
          child: YtFailedView(error: e, onRetry: onRetry),
        ),
        data: (d) => RefreshIndicator(
          onRefresh: () async => onRetry(),
          child: builder(d),
        ),
      ),
    );
  }
}
