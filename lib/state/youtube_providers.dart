import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../youtube/cache/yt_cached_fetch.dart';
import '../youtube/innertube/music_api.dart';
import '../youtube/models.dart';
import '../youtube/radio_controller.dart';
import '../youtube/yt_playback.dart';
import 'providers.dart';
import 'storage_providers.dart';
import 'ui_providers.dart';

const youtubeEnabledKey = 'yt_music_enabled';
const _autoplayKey = 'yt_music_autoplay';

/// YouTube Music on or off (default on). Off hides every YouTube surface and
/// leaves YouTube songs out of the library lists; the rows stay in the
/// database.
class YouTubeEnabledNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref.read(sharedPreferencesProvider).getBool(youtubeEnabledKey) ??
          true;
    } catch (_) {
      return true;
    }
  }

  Future<void> set(bool on) async {
    state = on;
    ref.read(repositoryProvider).setYoutubeVisible(on);
    ref.read(repositoryProvider).notifyChanged();
    try {
      await ref.read(sharedPreferencesProvider).setBool(youtubeEnabledKey, on);
    } catch (_) {}
  }
}

final youTubeEnabledProvider = NotifierProvider<YouTubeEnabledNotifier, bool>(
  YouTubeEnabledNotifier.new,
);

/// "Autoplay similar songs" (default on): a queue that ends in a YouTube song
/// is extended from its radio.
class YouTubeAutoplayNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref.read(sharedPreferencesProvider).getBool(_autoplayKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await ref.read(sharedPreferencesProvider).setBool(_autoplayKey, on);
    } catch (_) {}
  }
}

final youTubeAutoplayProvider = NotifierProvider<YouTubeAutoplayNotifier, bool>(
  YouTubeAutoplayNotifier.new,
);

/// The InnerTube API for browsing, search and radio. Overridden in main() with
/// the instance the stream resolver uses. Tests must override it with a fake:
/// the default throws, so no test reaches YouTube by accident.
final ytApiProvider = Provider<YtMusicApi>(
  (ref) => throw UnimplementedError(
    'ytApiProvider is overridden in main(); tests need a fake',
  ),
);

/// Stream sources, cache and downloads. Overridden in main() with the instance
/// the player uses.
final ytPlaybackProvider = Provider<YtPlayback>(
  (ref) => throw UnimplementedError(),
);

/// Radio for YouTube songs. Watches the queue while the app runs, so
/// autoplay works from any screen.
final ytRadioProvider = Provider<YtRadioController>((ref) {
  // The player is read lazily (not watched here): the App builds this provider
  // on every start, and widget tests that never create a player must still run.
  final controller = YtRadioController(
    api: ref.watch(ytApiProvider),
    addToQueue: (tracks) =>
        ref.read(playerServiceProvider).addAllToQueue(tracks),
    playQueue: (tracks) => ref.read(playerServiceProvider).playQueue(tracks),
    autoplay: () => ref.read(youTubeAutoplayProvider),
  );
  ref.listen(playerStateProvider, (_, next) {
    if (!ref.read(youTubeEnabledProvider)) return;
    unawaited(
      controller.onQueueChanged(
        queue: next.queue,
        upcomingCount: next.upcoming.length,
      ),
    );
  });
  return controller;
});

/// Failures of the YouTube lists are shown at once (with Retry), not retried
/// in the background: a provider that keeps retrying would look like loading.
Duration? _noRetry(int _, Object _) => null;

/// Every list request ends (an answer or an error) within [ytFetchDeadline],
/// so a spinner can never outlast it.
Future<T> _bounded<T>(Future<T> future) => ytWithDeadline(future);

/// Search results for one query and filter.
final ytSearchProvider = FutureProvider.autoDispose
    .family<YtSearchResult, (String, YtSearchFilter)>(
      (ref, key) => _bounded(
        ref.watch(ytApiProvider).search(key.$1, filter: key.$2),
      ),
      retry: _noRetry,
    );

/// Search suggestions for a partial query.
final ytSuggestionsProvider = FutureProvider.autoDispose
    .family<List<String>, String>(
      (ref, query) =>
          _bounded(ref.watch(ytApiProvider).searchSuggestions(query)),
      retry: _noRetry,
    );

final ytAlbumProvider = FutureProvider.autoDispose.family<YtAlbumPage, String>(
  (ref, browseId) => _bounded(ref.watch(ytApiProvider).browseAlbum(browseId)),
  retry: _noRetry,
);

final ytArtistProvider = FutureProvider.autoDispose
    .family<YtArtistPage, String>(
      (ref, browseId) => _bounded(ref.watch(ytApiProvider).browseArtist(browseId)),
      retry: _noRetry,
    );

final ytPlaylistProvider = FutureProvider.autoDispose
    .family<YtPlaylistPage, String>(
      (ref, playlistId) =>
          _bounded(ref.watch(ytApiProvider).browsePlaylist(playlistId)),
      retry: _noRetry,
    );
