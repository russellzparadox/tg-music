import '../../core/diagnostics.dart';
import '../../data/library_repository.dart';
import '../cache/yt_cache_store.dart';
import '../cache/yt_codec.dart';
import '../innertube/innertube_client.dart';
import '../innertube/music_api.dart';
import '../models.dart';
import '../../core/models/track.dart';
import 'yt_session.dart';

/// The signed-in account work: the account header, likes in both directions
/// and clearing the account's cache on sign-out. Everything here is best
/// effort: a failure is logged and the app keeps going.
class YtAccountService {
  YtAccountService({
    required this.api,
    required this.session,
    required this.cache,
    required this.repo,
    required this.syncLikes,
  });

  final YtMusicApi api;
  final YtSession session;
  final YtCacheStore? cache;
  final LibraryRepository repo;

  /// Whether likes are synced with YouTube Music (the setting).
  final bool Function() syncLikes;

  /// Shows the cached account at once, before the network answers.
  Future<void> loadCachedAccount() async {
    if (cache == null) return;
    try {
      final entry = await cache!.read(YtCacheKeys.account);
      if (entry != null) session.setAccount(decodeAccount(entry.json));
    } catch (e) {
      Diagnostics.log('yt', 'account: cache not read ($e)');
    }
  }

  /// Reads the account header from YouTube Music and saves it.
  Future<void> refreshAccount() async {
    if (!session.isSignedIn) return;
    try {
      final account = await api.accountMenu();
      if (account == null) return;
      session.setAccount(account);
      await cache?.write(YtCacheKeys.account, encodeAccount(account));
    } on YtException catch (e) {
      Diagnostics.log('yt', 'account: not refreshed (HTTP ${e.statusCode ?? '-'})');
    } catch (e) {
      Diagnostics.log('yt', 'account: not refreshed ($e)');
    }
  }

  /// Sends a like or unlike of [videoId] to YouTube Music. Skipped unless the
  /// session is signed in and the setting is on.
  Future<void> pushLike(String videoId, {required bool liked}) async {
    if (!syncLikes() || !session.isSignedIn) return;
    try {
      await api.setLiked(videoId, liked: liked);
      Diagnostics.log('yt', 'like sync: ${liked ? 'liked' : 'unliked'} a song');
    } on YtException catch (e) {
      Diagnostics.log('yt', 'like sync failed (HTTP ${e.statusCode ?? '-'})');
    } catch (e) {
      Diagnostics.log('yt', 'like sync failed ($e)');
    }
  }

  /// Marks the songs liked on YouTube Music as favourites in the app. Songs
  /// that are not in the library yet are added to it. Only adds likes: a song
  /// unliked on YouTube keeps its app like. Returns how many songs were marked.
  Future<int> pullLikes({int maxPages = 20}) async {
    if (!syncLikes() || !session.isSignedIn) return 0;
    var marked = 0;
    try {
      var page = await api.likedSongs();
      final all = <YtSong>[...page.songs];
      for (var i = 1; i < maxPages && page.continuation != null; i++) {
        page = await api.songsContinuation(page.continuation!);
        all.addAll(page.songs);
      }
      for (final song in all) {
        final track = Track.fromYtSong(song);
        await repo.upsertTracks([track]);
        await repo.addYoutubeToLibrary(track);
        final existing = await repo.trackById(track.id);
        if (existing != null && !existing.favorite) {
          await repo.setFavorite(track.id, true);
        }
        marked++;
      }
      Diagnostics.log('yt', 'likes pulled: $marked song(s)');
    } on YtException catch (e) {
      Diagnostics.log('yt', 'likes not pulled (HTTP ${e.statusCode ?? '-'})');
    } catch (e) {
      Diagnostics.log('yt', 'likes not pulled ($e)');
    }
    return marked;
  }

  /// Removes the cached pages that belong to the account.
  Future<void> clearAccountCache() async {
    try {
      await cache?.delete(YtCacheKeys.accountKeys);
    } catch (e) {
      Diagnostics.log('yt', 'sign-out: cache not cleared ($e)');
    }
  }
}
