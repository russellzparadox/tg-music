import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../data/yt_cache_dao.dart';
import '../youtube/auth/yt_account_service.dart';
import '../youtube/auth/yt_session.dart';
import '../youtube/cache/yt_cache_store.dart';
import '../youtube/cache/yt_cached_fetch.dart';
import '../youtube/cache/yt_codec.dart';
import '../youtube/models.dart';
import 'downloaded_only_providers.dart';
import 'providers.dart';
import 'storage_providers.dart';
import 'youtube_providers.dart';

const youtubeSyncLikesKey = 'yt_sync_likes';

/// The YouTube Music sign-in. Overridden in main() with the session that the
/// InnerTube client uses. The default is signed out with no storage, so a
/// widget test that never signs in needs no override and reaches no disk.
final ytSessionProvider = Provider<YtSession>(
  (ref) => YtSession(store: const NullCookieStore()),
);

/// The offline cache of YouTube Music pages (the library database).
/// Null when no library database is open (tests that do not need it).
final ytCacheProvider = Provider<YtCacheStore?>((ref) {
  try {
    return YtCacheDao(ref.watch(repositoryProvider).database);
  } catch (_) {
    return null;
  }
});

/// Sign-in state for the UI. Rebuilds whenever the session changes.
class YtAuthNotifier extends Notifier<YtAuthSnapshot> {
  @override
  YtAuthSnapshot build() {
    final session = ref.watch(ytSessionProvider);
    final sub = session.changes.listen((_) => state = session.snapshot);
    ref.onDispose(sub.cancel);
    return session.snapshot;
  }
}

final ytAuthProvider = NotifierProvider<YtAuthNotifier, YtAuthSnapshot>(
  YtAuthNotifier.new,
);

/// "Sync likes with YouTube Music" (default on).
class YtSyncLikesNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref.read(sharedPreferencesProvider).getBool(youtubeSyncLikesKey) ??
          true;
    } catch (_) {
      return true;
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await ref.read(sharedPreferencesProvider).setBool(youtubeSyncLikesKey, on);
    } catch (_) {}
  }
}

final ytSyncLikesProvider = NotifierProvider<YtSyncLikesNotifier, bool>(
  YtSyncLikesNotifier.new,
);

/// The account work (account header, like sync, cache clearing).
final ytAccountServiceProvider = Provider<YtAccountService>(
  (ref) => YtAccountService(
    api: ref.watch(ytApiProvider),
    session: ref.watch(ytSessionProvider),
    cache: ref.watch(ytCacheProvider),
    repo: ref.watch(repositoryProvider),
    syncLikes: () => ref.read(ytSyncLikesProvider),
  ),
);

/// Runs once per app run while signed in: shows the cached account, refreshes
/// it, and pulls liked songs. Watched by the YouTube screens so it starts with
/// them; keepAlive so it does not run twice.
final ytAccountBootProvider = Provider<void>((ref) {
  final session = ref.watch(ytSessionProvider);
  if (!session.isSignedIn) return;
  final service = ref.read(ytAccountServiceProvider);
  unawaited(() async {
    await service.loadCachedAccount();
    await service.refreshAccount();
    await service.pullLikes();
  }());
});

/// The home feed: cached first, then fresh. Keyed by sign-in state.
final ytHomeFeedProvider = StreamProvider.autoDispose<YtCachedView<YtHomeFeed>>((
  ref,
) {
  final api = ref.watch(ytApiProvider);
  final cache = ref.watch(ytCacheProvider);
  final signedIn = ref.watch(ytAuthProvider.select((a) => a.isSignedIn));
  return ytCachedPage<YtHomeFeed>(
    cache: cache,
    key: YtCacheKeys.home(signedIn: signedIn),
    decode: decodeHomeFeed,
    encode: encodeHomeFeed,
    isEmpty: (feed) => feed.shelves.isEmpty,
    fetch: () => api.browseHome(),
  );
});

/// Liked songs (first page). Empty stream of errors when signed out.
final ytLikedSongsProvider = StreamProvider.autoDispose<YtCachedView<List<YtSong>>>((
  ref,
) {
  final api = ref.watch(ytApiProvider);
  final cache = ref.watch(ytCacheProvider);
  return ytCachedPage<List<YtSong>>(
    cache: cache,
    key: YtCacheKeys.likedSongs,
    decode: decodeSongs,
    encode: encodeSongs,
    isEmpty: (songs) => songs.isEmpty,
    fetch: () async => (await api.likedSongs()).songs,
  );
});

/// Listening history (first page).
final ytHistoryProvider = StreamProvider.autoDispose<YtCachedView<List<YtSong>>>((
  ref,
) {
  final api = ref.watch(ytApiProvider);
  final cache = ref.watch(ytCacheProvider);
  return ytCachedPage<List<YtSong>>(
    cache: cache,
    key: YtCacheKeys.history,
    decode: decodeSongs,
    encode: encodeSongs,
    isEmpty: (songs) => songs.isEmpty,
    fetch: () async => (await api.history()).songs,
  );
});

/// Library playlists.
final ytLibraryPlaylistsProvider = StreamProvider.autoDispose<YtCachedView<List<YtPlaylist>>>((
  ref,
) {
  final api = ref.watch(ytApiProvider);
  final cache = ref.watch(ytCacheProvider);
  return ytCachedPage<List<YtPlaylist>>(
    cache: cache,
    key: YtCacheKeys.libraryPlaylists,
    decode: decodePlaylists,
    encode: encodePlaylists,
    isEmpty: (list) => list.isEmpty,
    fetch: () => api.likedPlaylists(),
  );
});

/// Video ids of YouTube songs that play with no network: downloaded or with a
/// cached stream. Empty when the lists cannot be read.
final ytOfflineIdsProvider = FutureProvider.autoDispose<Set<String>>((
  ref,
) async {
  final ids = <String>{};
  try {
    ids.addAll(await ref.watch(cachedYoutubeIdsProvider.future));
  } catch (_) {}
  try {
    final downloaded = await ref.watch(repositoryProvider).downloadedTracks();
    for (final t in downloaded) {
      if (t.isYoutube) ids.add(t.id.substring(Track.youtubePrefix.length));
    }
  } catch (_) {}
  return ids;
});
