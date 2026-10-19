import 'dart:io';
import 'dart:math' as math;

import 'package:handy_tdlib/api.dart' as td;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/audio_path.dart';
import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/library_repository.dart';
import '../player/player_service.dart';
import '../state/download_ahead_provider.dart';
import '../telegram/td_client.dart';

/// How much downloaded audio there is, in total and per chat (feature G).
class CacheStats {
  const CacheStats(
    this.totalBytes,
    this.trackCount,
    this.bytesByChat, {
    this.countByChat = const {},
    this.coversBytes = 0,
  });

  /// Bytes of downloaded songs (the DB sum of file sizes).
  final int totalBytes;
  final int trackCount;
  final Map<int, int> bytesByChat;

  /// Downloaded songs per chat; same keys as [bytesByChat].
  final Map<int, int> countByChat;

  /// Size of the cover images in `<appSupport>/covers`.
  final int coversBytes;
}

/// Deletes downloaded audio to free space and enforces the size limit
/// (feature G).
///
/// Files are removed through TDLib (`DeleteFile`) and then from disk, and the
/// DB row is cleared so the track shows as not downloaded. The playing track
/// and the next queue entries are never touched, so playback keeps working.
class CacheManager {
  CacheManager(
    this.client,
    this.repo,
    this.prefs,
    this.player, {
    Future<Directory> Function()? supportDir,
  }) : _supportDir = supportDir ?? getApplicationSupportDirectory;

  /// Null while Telegram is off: TDLib is then never asked for anything, and
  /// the Telegram-only steps (TDLib statistics, deleting Telegram files) are
  /// skipped.
  final TdClient? client;
  final LibraryRepository repo;
  final SharedPreferences prefs;
  final PlayerService player;
  final Future<Directory> Function() _supportDir;

  static const _maxKey = 'cache_max_bytes';
  static const _favoritesKey = 'cache_keep_favorites';

  /// Parallel DeleteFile calls; enough to be quick without flooding TDLib.
  static const _concurrency = 4;

  /// Upper bound for the TDLib statistics call so the screen never hangs.
  static const _tdlibStatsTimeout = Duration(seconds: 10);

  /// DB-only and fast: no TDLib round trip. See [tdlibBytes] for TDLib's total.
  Future<CacheStats> stats() async {
    final total = await repo.downloadedBytes();
    final tracks = await repo.downloadedTracks();
    final bytesByChat = <int, int>{};
    final countByChat = <int, int>{};
    for (final t in tracks) {
      bytesByChat[t.chatId] = (bytesByChat[t.chatId] ?? 0) + t.fileSize;
      countByChat[t.chatId] = (countByChat[t.chatId] ?? 0) + 1;
    }

    return CacheStats(
      total,
      tracks.length,
      bytesByChat,
      countByChat: countByChat,
      coversBytes: await _coversBytes(),
    );
  }

  /// TDLib's own total, which also counts partial and streamed files. Slow,
  /// so it is fetched separately from [stats]. Null when TDLib cannot answer
  /// (for example, offline or after the timeout).
  Future<int?> tdlibBytes() async {
    final c = client;
    if (c == null) return null;
    try {
      final s = await c.send<td.StorageStatistics>(
        const td.GetStorageStatistics(chatLimit: 100),
        timeout: _tdlibStatsTimeout,
      );
      return s.size;
    } catch (e) {
      Diagnostics.log('storage', 'TDLib storage statistics unavailable: $e');
      return null;
    }
  }

  /// Removes one song's file and marks it as not downloaded. Returns bytes
  /// freed (the track's size).
  Future<int> clearTrack(Track t) async {
    // A device song's file is the user's: nothing is removed, nothing changes.
    if (t.isDevice) return 0;
    await _removeFile(t);
    await repo.clearLocalPaths([t.id]);
    return t.fileSize;
  }

  /// Removes every downloaded song of [chatId]. Returns bytes freed.
  Future<int> clearChat(int chatId) => _clear(chatId: chatId);

  /// Removes every downloaded song. Returns bytes freed.
  Future<int> clearAll() => _clear();

  /// 0 means unlimited.
  int get maxBytes => prefs.getInt(_maxKey) ?? 0;

  Future<void> setMaxBytes(int bytes) async {
    await prefs.setInt(_maxKey, bytes);
  }

  /// When true, favorites are skipped by the limit enforcement.
  bool get keepFavorites => prefs.getBool(_favoritesKey) ?? true;

  Future<void> setKeepFavorites(bool keep) async {
    await prefs.setBool(_favoritesKey, keep);
  }

  /// Trims downloads to 90% of [maxBytes], least recently played first.
  /// The 10% gap stops it from running again after every download. Returns
  /// bytes freed.
  Future<int> enforceLimit() async {
    final limit = maxBytes;
    if (limit == 0) return 0;
    var total = await repo.downloadedBytes();
    if (total <= limit) return 0;

    final target = (limit * 0.9).floor();
    final protectedIds = _protectedIds(ahead: _aheadWindow);
    final keepFavorites = this.keepFavorites;
    var freed = 0;
    var removed = 0;
    for (final t in await repo.downloadedTracksLru()) {
      if (total <= target) break;
      if (protectedIds.contains(t.id)) continue;
      if (keepFavorites && t.favorite) continue;
      try {
        freed += await clearTrack(t);
        total -= t.fileSize;
        removed++;
      } catch (e) {
        Diagnostics.log('storage', 'Limit cleanup skipped ${t.id}: $e');
      }
    }
    Diagnostics.log(
      'storage',
      'Cache limit $limit bytes: removed $removed song(s), freed $freed bytes',
    );
    return freed;
  }

  Future<int> _clear({int? chatId}) async {
    final before = await repo.downloadedBytes(chatId: chatId);
    final protectedIds = _protectedIds(ahead: _aheadWindow);
    final victims = (await repo.downloadedTracks(chatId: chatId))
        .where((t) => !protectedIds.contains(t.id))
        .toList();

    await _forEachLimited(victims, (t) async {
      try {
        await _removeFile(t);
        await repo.clearLocalPaths([t.id]);
      } catch (e) {
        Diagnostics.log('storage', 'Could not remove ${t.id}: $e');
      }
    });

    final after = await repo.downloadedBytes(chatId: chatId);
    return math.max(0, before - after);
  }

  /// Upcoming songs kept on disk: at least 2, and at least the download-ahead
  /// count, so prefetched songs are not evicted right after they arrive.
  static int get _aheadWindow => math.max(2, DownloadAheadPrefs.current);

  /// Ids that must stay on disk. When shuffle is on, the whole queue is
  /// protected, since the next track is unpredictable. Otherwise these are
  /// the playing track and the next [ahead] entries of the queue.
  Set<String> _protectedIds({required int ahead}) {
    final snap = player.snapshot;
    if (snap.shuffle) return {for (final t in snap.queue) t.id};
    final index = snap.index;
    if (index == null) return {};
    final ids = <String>{snap.queue[index].id};
    for (final i in snap.upcoming.take(ahead)) {
      ids.add(snap.queue[i].id);
    }
    return ids;
  }

  /// Deletes the TDLib file and the local copy. TDLib's "not found" answers
  /// (400/404) are fine: the file is already gone from its side.
  Future<void> _removeFile(Track t) async {
    if (t.isDevice) return; // never delete a device song's file
    if (!t.isYoutube) await _removeTelegramFile(t);
    await _removeLocalFile(t);
  }

  Future<void> _removeTelegramFile(Track t) async {
    final c = client;
    if (c == null) return;
    try {
      // A stored file id can belong to another file after a restart, so only
      // delete it through TDLib when it is still this song's file.
      final file = await c.send<td.File>(td.GetFile(fileId: t.fileId));
      if (file.remote.uniqueId == t.remoteUniqueId) {
        await c.send<td.Ok>(td.DeleteFile(fileId: t.fileId));
      }
    } on TdException catch (e) {
      if (e.code != 400 && e.code != 404) rethrow;
    }
  }

  /// Deletes the app's own copy of the song (a Telegram download or a YouTube
  /// download; both live in app-owned folders).
  Future<void> _removeLocalFile(Track t) async {
    // Callers normally pass the DB row; fall back to it for a bare Track.
    final path = t.localPath ?? (await repo.trackById(t.id))?.localPath;
    if (path == null || path.isEmpty || isNonAudioPath(path)) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e) {
      Diagnostics.log('storage', 'Could not delete $path: ${e.message}');
    }
  }

  Future<int> _coversBytes() async {
    try {
      final support = await _supportDir();
      final dir = Directory(p.join(support.path, 'covers'));
      if (!await dir.exists()) return 0;
      var sum = 0;
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is File) sum += (await entry.stat()).size;
      }
      return sum;
    } catch (e) {
      Diagnostics.log('storage', 'Could not measure covers: $e');
      return 0;
    }
  }

  /// Runs [action] for each item with at most [_concurrency] in flight.
  Future<void> _forEachLimited<T>(
    List<T> items,
    Future<void> Function(T item) action,
  ) async {
    var next = 0;
    Future<void> worker() async {
      while (next < items.length) {
        final item = items[next++];
        await action(item);
      }
    }

    await Future.wait([
      for (var i = 0; i < _concurrency && i < items.length; i++) worker(),
    ]);
  }
}
