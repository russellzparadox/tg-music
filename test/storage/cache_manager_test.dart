import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as tl;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/storage/cache_manager.dart';
import 'package:tg_music/telegram/td_client.dart';

/// Records TDLib calls; storage answers come back as fixed numbers.
class _FakeTd extends Fake implements TdClient {
  final deleted = <int>[];
  /// fileId -> TDLib error code to answer DeleteFile with.
  final deleteErrors = <int, int>{};
  bool statsFail = false;
  int statsCalls = 0;

  @override
  Future<T> send<T extends tl.TdObject>(
    tl.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (fn is tl.DeleteFile) {
      final code = deleteErrors[fn.fileId];
      if (code != null) throw TdException(code, 'FILE_NOT_FOUND');
      deleted.add(fn.fileId);
      return const tl.Ok() as T;
    }
    if (fn is tl.GetFile) {
      final code = deleteErrors[fn.fileId];
      if (code != null) throw TdException(code, 'FILE_NOT_FOUND');
      return tl.File(
        id: fn.fileId,
        size: 100,
        expectedSize: 100,
        local: const tl.LocalFile(
          path: '',
          canBeDownloaded: true,
          canBeDeleted: true,
          isDownloadingActive: false,
          isDownloadingCompleted: true,
          downloadOffset: 0,
          downloadedPrefixSize: 100,
          downloadedSize: 100,
        ),
        remote: tl.RemoteFile(
          id: 'r',
          uniqueId: 'ru${fn.fileId - 1000}',
          isUploadingActive: false,
          isUploadingCompleted: false,
          uploadedSize: 0,
        ),
      ) as T;
    }
    if (fn is tl.GetStorageStatistics) {
      statsCalls++;
      if (statsFail) throw TdException(500, 'offline');
      return _stats() as T;
    }
    throw UnimplementedError('${fn.runtimeType}');
  }

  tl.StorageStatistics _stats() =>
      const tl.StorageStatistics(size: 42, count: 0, byChat: []);
}

/// Only the queue matters to CacheManager.
class _FakePlayer extends Fake implements PlayerService {
  _FakePlayer(this._snap);
  final PlayerSnapshot _snap;
  @override
  PlayerSnapshot get snapshot => _snap;
}

Track _track(int n, {int chat = 1, int size = 100, bool favorite = false}) =>
    Track(
      id: '${chat}_$n',
      chatId: chat,
      messageId: n,
      fileId: 1000 + n,
      remoteUniqueId: 'ru$n',
      title: 'Song $n',
      duration: Duration.zero,
      fileSize: size,
      mimeType: 'audio/mpeg',
      fileName: 'song$n.mp3',
      dateAdded: DateTime(2024),
      favorite: favorite,
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late SharedPreferences prefs;
  late Directory dir;
  late _FakeTd td;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    dir = Directory.systemTemp.createTempSync('cache_manager_test');
    td = _FakeTd();
  });

  tearDown(() async {
    await repo.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Inserts [tracks] as downloaded, each with a real file on disk.
  Future<void> addDownloaded(List<Track> tracks) async {
    await repo.upsertTracks(tracks);
    for (final t in tracks) {
      final path = '${dir.path}/${t.id}.mp3';
      File(path).writeAsBytesSync(List.filled(4, 0));
      await repo.saveDownloadResult(t.id, fileId: t.fileId, localPath: path);
    }
  }

  Future<void> setTimes(String id, {int? lastPlayed, int? downloadedAt}) =>
      repo.database.update(
        'tracks',
        {'last_played': ?lastPlayed, 'downloaded_at': ?downloadedAt},
        where: 'id = ?',
        whereArgs: [id],
      );

  CacheManager cacheWith({
    PlayerSnapshot snapshot = const PlayerSnapshot(),
    Future<Directory> Function()? supportDir,
  }) =>
      CacheManager(
        td,
        repo,
        prefs,
        _FakePlayer(snapshot),
        supportDir: supportDir,
      );

  test('clearTrack deletes the TDLib file and disk copy, then unmarks it',
      () async {
    final t = _track(1, size: 100);
    await addDownloaded([t]);
    final path = (await repo.trackById(t.id))!.localPath!;
    final cache = cacheWith();

    expect(await cache.clearTrack(t), 100);

    expect(td.deleted, [t.fileId]);
    expect(File(path).existsSync(), isFalse);
    expect((await repo.trackById(t.id))!.isDownloaded, isFalse);
    expect(await repo.downloadedBytes(), 0);
  });

  test('clearTrack never deletes a TDLib file that now belongs to another file',
      () async {
    final t = _track(1, size: 100).copyWith(fileId: 1007); // id reused by "ru7"
    await addDownloaded([t]);
    final path = (await repo.trackById(t.id))!.localPath!;

    await cacheWith().clearTrack(t);

    expect(td.deleted, isEmpty);
    expect(File(path).existsSync(), isFalse, reason: 'the song copy still goes');
  });

  test('clearTrack treats TDLib 404 as already gone and still cleans up',
      () async {
    final t = _track(1);
    await addDownloaded([t]);
    td.deleteErrors[t.fileId] = 404;
    final path = (await repo.trackById(t.id))!.localPath!;

    await cacheWith().clearTrack(t);

    expect(File(path).existsSync(), isFalse);
    expect((await repo.trackById(t.id))!.isDownloaded, isFalse);
  });

  test('clearAll skips the playing track and the next queue entry', () async {
    final tracks = [for (var i = 1; i <= 4; i++) _track(i, size: 100)];
    await addDownloaded(tracks);
    final cache = cacheWith(
      snapshot: PlayerSnapshot(queue: tracks.sublist(0, 2), index: 0),
    );

    final freed = await cache.clearAll();

    expect(freed, 200);
    expect(td.deleted, unorderedEquals([tracks[2].fileId, tracks[3].fileId]));
    expect(await repo.downloadedBytes(), 200);
    expect((await repo.trackById(tracks[0].id))!.isDownloaded, isTrue);
    expect((await repo.trackById(tracks[1].id))!.isDownloaded, isTrue);
  });

  test('clearAll keeps the whole queue when shuffle is on', () async {
    final tracks = [for (var i = 1; i <= 4; i++) _track(i, size: 100)];
    await addDownloaded(tracks);
    final cache = cacheWith(
      snapshot: PlayerSnapshot(queue: tracks, index: 0, shuffle: true),
    );

    expect(await cache.clearAll(), 0);

    expect(td.deleted, isEmpty);
    expect(await repo.downloadedBytes(), 400);
  });

  test('clearChat only touches that chat', () async {
    await addDownloaded([
      _track(1, chat: 1),
      _track(2, chat: 1),
      _track(3, chat: 2, size: 300),
    ]);

    final freed = await cacheWith().clearChat(1);

    expect(freed, 200);
    expect(await repo.downloadedBytes(chatId: 1), 0);
    expect(await repo.downloadedBytes(chatId: 2), 300);
  });

  test('stats report DB totals per chat, TDLib size and cover files',
      () async {
    await addDownloaded([
      _track(1, chat: 1, size: 100),
      _track(2, chat: 1, size: 50),
      _track(3, chat: 2, size: 300),
    ]);
    final support = Directory('${dir.path}/support')..createSync();
    Directory('${support.path}/covers').createSync();
    File('${support.path}/covers/a.jpg').writeAsBytesSync(List.filled(24, 0));
    File('${support.path}/covers/b.jpg').writeAsBytesSync(List.filled(6, 0));

    final stats = await cacheWith(supportDir: () async => support).stats();

    expect(stats.totalBytes, 450);
    expect(stats.trackCount, 3);
    expect(stats.bytesByChat, {1: 150, 2: 300});
    expect(stats.countByChat, {1: 2, 2: 1});
    expect(stats.coversBytes, 30);
  });

  test('stats never call TDLib, so they work when TDLib is down', () async {
    td.statsFail = true;
    await addDownloaded([_track(1, size: 100)]);
    final stats = await cacheWith(supportDir: () async => dir).stats();
    expect(stats.totalBytes, 100);
    expect(stats.coversBytes, 0);
    expect(td.statsCalls, 0);
  });

  test('tdlibBytes returns TDLib total, or null when it cannot answer',
      () async {
    expect(await cacheWith().tdlibBytes(), 42);
    expect(td.statsCalls, 1);

    td.statsFail = true;
    expect(await cacheWith().tdlibBytes(), isNull);
  });

  test('limit and keep-favorites settings persist in preferences', () async {
    final cache = cacheWith();
    expect(cache.maxBytes, 0);
    expect(cache.keepFavorites, isTrue);

    await cache.setMaxBytes(1024 * 1024 * 1024);
    await cache.setKeepFavorites(false);

    expect(cacheWith().maxBytes, 1024 * 1024 * 1024);
    expect(cacheWith().keepFavorites, isFalse);
  });

  test('enforceLimit does nothing when unlimited or under the limit',
      () async {
    await addDownloaded([_track(1), _track(2)]);
    final cache = cacheWith();

    expect(await cache.enforceLimit(), 0);
    await cache.setMaxBytes(200);
    expect(await cache.enforceLimit(), 0);
    expect(td.deleted, isEmpty);
  });

  test('enforceLimit removes least recently used first down to 90%', () async {
    // 4 x 100 bytes, limit 250: target is 225, so two songs must go.
    final tracks = [for (var i = 1; i <= 4; i++) _track(i)];
    await addDownloaded(tracks);
    // Song 1 was never played: its download time (1000) is used instead.
    await setTimes(tracks[0].id, downloadedAt: 1000);
    await setTimes(tracks[1].id, lastPlayed: 5000);
    await setTimes(tracks[2].id, lastPlayed: 3000);
    await setTimes(tracks[3].id, lastPlayed: 6000);
    final cache = cacheWith();
    await cache.setMaxBytes(250);

    final freed = await cache.enforceLimit();

    expect(freed, 200);
    expect(td.deleted, [tracks[0].fileId, tracks[2].fileId]);
    expect(await repo.downloadedBytes(), 200);
  });

  test('enforceLimit keeps favorites and the playing or next tracks',
      () async {
    final tracks = [
      _track(1, favorite: true),
      _track(2),
      _track(3),
      _track(4),
      _track(5),
    ];
    await addDownloaded(tracks);
    for (var i = 0; i < tracks.length; i++) {
      await setTimes(tracks[i].id, lastPlayed: 1000 + i);
    }
    // Track 2 is playing, so 3 and 4 are the next two and are protected too.
    await DownloadAheadPrefs.set(2);
    final cache = cacheWith(
      snapshot: PlayerSnapshot(queue: tracks, index: 1),
    );
    await cache.setMaxBytes(100);

    await cache.enforceLimit();

    // Only track 5 is removable (1 is a favorite), and it is not enough alone,
    // but nothing else may be touched.
    expect(td.deleted, [tracks[4].fileId]);
    expect(await repo.downloadedBytes(), 400);
  });

  test('enforceLimit protects the download-ahead window when it is larger',
      () async {
    final tracks = [for (var i = 1; i <= 5; i++) _track(i)];
    await addDownloaded(tracks);
    for (var i = 0; i < tracks.length; i++) {
      await setTimes(tracks[i].id, lastPlayed: 1000 + i);
    }
    // Playing track 2 with five songs ahead: only track 1 is outside the window.
    await DownloadAheadPrefs.set(5);
    final cache = cacheWith(
      snapshot: PlayerSnapshot(queue: tracks, index: 1),
    );
    await cache.setMaxBytes(100);

    await cache.enforceLimit();

    expect(td.deleted, [tracks[0].fileId]);
  });

  test('enforceLimit ignores favorites when keepFavorites is off', () async {
    final tracks = [_track(1, favorite: true), _track(2)];
    await addDownloaded(tracks);
    await setTimes(tracks[0].id, lastPlayed: 1000);
    await setTimes(tracks[1].id, lastPlayed: 2000);
    final cache = cacheWith();
    await cache.setKeepFavorites(false);
    await cache.setMaxBytes(100);

    await cache.enforceLimit();

    // Without the favorite guard, plain LRU order removes song 1 then song 2.
    expect(td.deleted, [tracks[0].fileId, tracks[1].fileId]);
  });
}
