import 'dart:io';
import 'dart:math' as math;

import 'package:handy_tdlib/api.dart' as td;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/library_repository.dart';
import '../player/player_service.dart';
import '../telegram/td_client.dart';

/// How much downloaded audio there is, in total and per chat (feature G).
class CacheStats {
  const CacheStats(
    this.totalBytes,
    this.trackCount,
    this.bytesByChat, {
    this.countByChat = const {},
    this.tdlibBytes,
    this.coversBytes = 0,
  });

  /// Bytes of downloaded songs (the DB sum of file sizes).
  final int totalBytes;
  final int trackCount;
  final Map<int, int> bytesByChat;

  /// Downloaded songs per chat; same keys as [bytesByChat].
  final Map<int, int> countByChat;

  /// TDLib's own total, which also counts partial and streamed files. Null
  /// when TDLib could not answer (for example, offline at start).
  final int? tdlibBytes;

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

  final TdClient client;
  final LibraryRepository repo;
  final SharedPreferences prefs;
  final PlayerService player;
  final Future<Directory> Function() _supportDir;

  static const _maxKey = 'cache_max_bytes';
  static const _favoritesKey = 'cache_keep_favorites';

  /// Parallel DeleteFile calls; enough to be quick without flooding TDLib.
  static const _concurrency = 4;

  /// Upper bound for the TDLib statistics call so the screen never hangs.
  static const _statsTimeout = Duration(seconds: 15);

  Future<CacheStats> stats() async {
    final total = await repo.downloadedBytes();
    final tracks = await repo.downloadedTracks();
    final bytesByChat = <int, int>{};
    final countByChat = <int, int>{};
    for (final t in tracks) {
      bytesByChat[t.chatId] = (bytesByChat[t.chatId] ?? 0) + t.fileSize;
      countByChat[t.chatId] = (countByChat[t.chatId] ?? 0) + 1;
    }

    int? tdlibBytes;
    try {
      final s = await client.send<td.StorageStatistics>(
        const td.GetStorageStatistics(chatLimit: 100),
        timeout: _statsTimeout,
      );
      tdlibBytes = s.size;
    } catch (e) {
      Diagnostics.log('storage', 'TDLib storage statistics unavailable: $e');
    }

    return CacheStats(
      total,
      tracks.length,
      bytesByChat,
      countByChat: countByChat,
      tdlibBytes: tdlibBytes,
      coversBytes: await _coversBytes(),
    );
  }

  /// Removes one song's file and marks it as not downloaded. Returns bytes
  /// freed (the track's size).
  Future<int> clearTrack(Track t) async {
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
    final protectedIds = _protectedIds(ahead: 2);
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
    final protectedIds = _protectedIds(ahead: 1);
    final victims = (await repo.downloadedTracks(chatId: chatId))
        .where((t) => !protectedIds.contains(t.id))
        .toList();

    final removed = <String>[];
    await _forEachLimited(victims, (t) async {
      try {
        await _removeFile(t);
        removed.add(t.id);
      } catch (e) {
        Diagnostics.log('storage', 'Could not remove ${t.id}: $e');
      }
    });
    await repo.clearLocalPaths(removed);

    // Drops partial audio files that TDLib still holds for these chats.
    try {
      await client.send<td.StorageStatistics>(
        td.OptimizeStorage(
          size: -1,
          ttl: -1,
          count: -1,
          immunityDelay: 0,
          fileTypes: const [td.FileTypeAudio()],
          chatIds: chatId == null ? const [] : [chatId],
          excludeChatIds: const [],
          returnDeletedFileStatistics: false,
          chatLimit: 20,
        ),
      );
    } catch (e) {
      Diagnostics.log('storage', 'OptimizeStorage failed: $e');
    }

    final after = await repo.downloadedBytes(chatId: chatId);
    return math.max(0, before - after);
  }

  /// Ids that must stay on disk: the playing track and the next [ahead]
  /// entries of the queue.
  Set<String> _protectedIds({required int ahead}) {
    final snap = player.snapshot;
    final index = snap.index;
    if (index == null) return {};
    final ids = <String>{};
    for (var i = index; i <= index + ahead && i < snap.queue.length; i++) {
      ids.add(snap.queue[i].id);
    }
    return ids;
  }

  /// Deletes the TDLib file and the local copy. TDLib's "not found" answers
  /// (400/404) are fine: the file is already gone from its side.
  Future<void> _removeFile(Track t) async {
    try {
      await client.send<td.Ok>(td.DeleteFile(fileId: t.fileId));
    } on TdException catch (e) {
      if (e.code != 400 && e.code != 404) rethrow;
    }
    // Callers normally pass the DB row; fall back to it for a bare Track.
    final path = t.localPath ?? (await repo.trackById(t.id))?.localPath;
    if (path == null || path.isEmpty) return;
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
