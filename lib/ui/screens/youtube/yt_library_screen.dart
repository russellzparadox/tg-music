import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../state/yt_account_providers.dart';
import '../../../state/network_providers.dart';
import '../../../youtube/cache/yt_cached_fetch.dart';
import '../../../youtube/models.dart';
import '../../widgets/home_carousel.dart';
import '../../widgets/message_view.dart';
import '../../widgets/youtube/yt_widgets.dart';
import 'yt_account_actions.dart';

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
        appBar: AppBar(title: const Text('YouTube Music library')),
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
      appBar: AppBar(title: const Text('YouTube Music library')),
      body: CustomScrollView(
        slivers: [
          if (offlineNote)
            const SliverToBoxAdapter(child: YtOfflineNote()),
          SliverToBoxAdapter(
            child: _ListState<YtPlaylist>(
              async: playlists,
              onRetry: () => ref.invalidate(ytLibraryPlaylistsProvider),
              empty: 'No library playlists yet',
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
            playable: playableSong,
          ),
          _SongsSection(
            title: 'History',
            async: history,
            onRetry: () => ref.invalidate(ytHistoryProvider),
            playable: playableSong,
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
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
    required this.playable,
  });

  final String title;
  final AsyncValue<YtCachedView<List<YtSong>>> async;
  final VoidCallback onRetry;
  final bool Function(Track track) playable;

  @override
  Widget build(BuildContext context) {
    final songs = async.value?.data;
    final tracks = [for (final s in songs ?? const <YtSong>[]) Track.fromYtSong(s)];
    final failed = async.hasError || (async.value?.error != null && songs == null);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: HomeSectionHeader(title: title)),
        if (songs == null && failed)
          SliverToBoxAdapter(
            child: SizedBox(height: 200, child: YtErrorView(onRetry: onRetry)),
          )
        else if (songs == null)
          const SliverToBoxAdapter(
            child: SizedBox(
              height: 120,
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (tracks.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                'Nothing here yet',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: tracks.length,
            itemBuilder: (_, i) => YtSongRow(
              tracks: tracks,
              index: i,
              playable: playable,
            ),
          ),
      ],
    );
  }
}

/// A list that is either a carousel of items, an error with Retry, or a
/// spinner while nothing is cached yet.
class _ListState<T> extends StatelessWidget {
  const _ListState({
    required this.async,
    required this.onRetry,
    required this.empty,
    required this.builder,
  });

  final AsyncValue<YtCachedView<List<T>>> async;
  final VoidCallback onRetry;
  final String empty;
  final Widget Function(List<T> items) builder;

  @override
  Widget build(BuildContext context) {
    final view = async.value;
    final items = view?.data;
    if (items == null) {
      if (async.hasError || view?.error != null) {
        return SizedBox(height: 240, child: YtErrorView(onRetry: onRetry));
      }
      return const SizedBox(
        height: homeCarouselHeight,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Text(empty, style: Theme.of(context).textTheme.bodyMedium),
      );
    }
    return builder(items);
  }
}
