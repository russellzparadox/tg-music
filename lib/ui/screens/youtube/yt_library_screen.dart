import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../state/yt_account_providers.dart';
import '../../../state/network_providers.dart';
import '../../../youtube/cache/yt_cached_fetch.dart';
import '../../../youtube/models.dart';
import '../../widgets/expressive_loader.dart';
import '../../widgets/home_carousel.dart';
import '../../widgets/message_view.dart';
import '../../widgets/youtube/yt_widgets.dart';
import 'yt_account_actions.dart';
import 'yt_status_views.dart';

/// Height of every library list while it loads or fails, so a section does
/// not jump in height when it resolves.
const double libraryStateHeight = 200;

/// The YouTube Music library of the signed-in account: library playlists,
/// liked music and history. Each list shows the saved copy at once, then the
/// fresh one. Offline, songs that are saved or cached play and the rest are
/// dimmed.
class YtLibraryScreen extends ConsumerWidget {
  const YtLibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(ytAuthProvider);
    if (!auth.isSignedIn) {
      return Scaffold(
        appBar: AppBar(
          title: const Text(
            'Your library',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: MessageView(
          icon: Icons.library_music_outlined,
          title: 'Sign in to see your library',
          message:
              'Liked music, library playlists and history come from your '
              'YouTube Music account.',
          action: FilledButton(
            onPressed: () => signInToYtMusic(context, ref),
            child: const Text('Sign in'),
          ),
        ),
      );
    }

    final online = ref.watch(networkOnlineProvider);
    final offlineIds =
        ref.watch(ytOfflineIdsProvider).value ?? const <String>{};
    bool playableSong(Track t) =>
        ytTrackPlayable(t, online: online, offlineIds: offlineIds);
    bool playableItem(YtItem i) =>
        ytItemPlayable(i, online: online, offlineIds: offlineIds);

    final playlists = ref.watch(ytLibraryPlaylistsProvider);
    final liked = ref.watch(ytLikedSongsProvider);
    final history = ref.watch(ytHistoryProvider);
    final offlineNote =
        !online ||
        (playlists.value?.offline ?? false) ||
        (liked.value?.offline ?? false) ||
        (history.value?.offline ?? false);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Your library',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(ytLibraryPlaylistsProvider);
          ref.invalidate(ytLikedSongsProvider);
          ref.invalidate(ytHistoryProvider);
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (offlineNote) const SliverToBoxAdapter(child: YtOfflineNote()),
            SliverToBoxAdapter(
              child: _ListState<YtPlaylist>(
                title: 'Library playlists',
                async: playlists,
                onRetry: () => ref.invalidate(ytLibraryPlaylistsProvider),
                empty: 'No playlists in your library yet',
                builder: (items) => YtShelfRow(
                  title: 'Library playlists',
                  items: items,
                  playable: playableItem,
                ),
              ),
            ),
            _SongsSection(
              title: 'Liked music',
              async: liked,
              onRetry: () => ref.invalidate(ytLikedSongsProvider),
              empty: 'No liked songs yet',
              playable: playableSong,
            ),
            _SongsSection(
              title: 'History',
              async: history,
              onRetry: () => ref.invalidate(ytHistoryProvider),
              empty: 'No history yet',
              playable: playableSong,
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }
}

/// One list of songs under a title, as sliver rows.
class _SongsSection extends StatelessWidget {
  const _SongsSection({
    required this.title,
    required this.async,
    required this.onRetry,
    required this.empty,
    required this.playable,
  });

  final String title;
  final AsyncValue<YtCachedView<List<YtSong>>> async;
  final VoidCallback onRetry;
  final String empty;
  final bool Function(Track track) playable;

  @override
  Widget build(BuildContext context) {
    final songs = async.value?.data;
    final tracks = [
      for (final s in songs ?? const <YtSong>[]) Track.fromYtSong(s),
    ];
    final error = async.hasError ? async.error : async.value?.error;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: HomeSectionHeader(title: title)),
        if (songs == null && error != null)
          SliverToBoxAdapter(
            child: SizedBox(
              height: libraryStateHeight,
              child: YtFailedView(error: error, onRetry: onRetry),
            ),
          )
        else if (songs == null)
          const SliverToBoxAdapter(
            child: SizedBox(
              height: libraryStateHeight,
              child: Center(child: ExpressiveLoader(size: 40)),
            ),
          )
        else if (tracks.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(empty, style: Theme.of(context).textTheme.bodyMedium),
            ),
          )
        else
          SliverList.builder(
            itemCount: tracks.length,
            itemBuilder: (_, i) =>
                YtSongRow(tracks: tracks, index: i, playable: playable),
          ),
      ],
    );
  }
}

/// A list that is either a carousel of items (with its own heading), an error
/// with Retry, or a spinner while nothing is cached yet. The heading shows in
/// every state, so an empty or loading list still says what it is.
class _ListState<T> extends StatelessWidget {
  const _ListState({
    required this.title,
    required this.async,
    required this.onRetry,
    required this.empty,
    required this.builder,
  });

  final String title;
  final AsyncValue<YtCachedView<List<T>>> async;
  final VoidCallback onRetry;
  final String empty;
  final Widget Function(List<T> items) builder;

  @override
  Widget build(BuildContext context) {
    final view = async.value;
    final items = view?.data;
    if (items == null) {
      final error = async.hasError ? async.error : view?.error;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HomeSectionHeader(title: title),
          if (error != null)
            SizedBox(
              height: libraryStateHeight,
              child: YtFailedView(error: error, onRetry: onRetry),
            )
          else
            const SizedBox(
              height: libraryStateHeight,
              child: Center(child: ExpressiveLoader(size: 40)),
            ),
        ],
      );
    }
    if (items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HomeSectionHeader(title: title),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(empty, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      );
    }
    return builder(items);
  }
}
