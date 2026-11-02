import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/td_client.dart';

/// Fake TDLib: DownloadFile answers "active", and [finish] later sends the
/// completed updateFile, like a real download that ends a while after.
class _FakeTdClient extends Fake implements TdClient {
  final updatesController = StreamController<td.TdObject>.broadcast();
  final downloadRequests = <int>[];
  final getMessageCalls = <int>[];

  /// messageId -> file id GetMessage reports; absent = GetMessage fails.
  final messageFileIds = <int, int>{};

  /// file id -> remote unique id TDLib reports; absent = 'u'.
  final uniqueIds = <int, String>{};

  /// file id -> downloaded prefix size; absent = 0 (nothing on disk).
  final prefixSizes = <int, int>{};
  final getFileCalls = <int>[];

  @override
  Stream<td.TdObject> get updates => updatesController.stream;

  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (fn is td.DownloadFile) {
      downloadRequests.add(fn.fileId);
      return _file(
        fn.fileId,
        path: '',
        active: true,
        done: false,
        unique: uniqueIds[fn.fileId] ?? 'u',
      ) as T;
    }
    if (fn is td.GetFileDownloadedPrefixSize) {
      return td.FileDownloadedPrefixSize(size: prefixSizes[fn.fileId] ?? 0)
          as T;
    }
    if (fn is td.GetFile) {
      getFileCalls.add(fn.fileId);
      return _partial(fn.fileId, prefixSizes[fn.fileId] ?? 0) as T;
    }
    if (fn is td.GetMessage) {
      getMessageCalls.add(fn.messageId);
      final id = messageFileIds[fn.messageId];
      if (id == null) throw TdException(404, 'Message not found');
      return td.Message(
        id: fn.messageId,
        senderId: td.MessageSenderUser(userId: 1),
        chatId: fn.chatId,
        isOutgoing: false,
        isPinned: false,
        isFromOffline: false,
        canBeSaved: false,
        hasTimestampedMedia: false,
        isChannelPost: true,
        isTopicMessage: false,
        containsUnreadMention: false,
        date: 0,
        editDate: 0,
        unreadReactions: const [],
        messageThreadId: 0,
        savedMessagesTopicId: 0,
        selfDestructIn: 0.0,
        autoDeleteIn: 0.0,
        viaBotUserId: 0,
        senderBusinessBotUserId: 0,
        senderBoostCount: 0,
        authorSignature: '',
        mediaAlbumId: 0,
        effectId: 0,
        hasSensitiveContent: false,
        restrictionReason: '',
        content: td.MessageAudio(
          audio: td.Audio(
            duration: 1,
            title: '',
            performer: '',
            fileName: '',
            mimeType: 'audio/mpeg',
            externalAlbumCovers: const [],
            audio: _file(
              id,
              path: '',
              active: false,
              done: false,
              unique: uniqueIds[id] ?? 'u',
            ),
          ),
          caption: td.FormattedText(text: '', entities: const []),
        ),
      ) as T;
    }
    throw UnimplementedError('${fn.runtimeType}');
  }

  void progress(int fileId, int downloaded) =>
      updatesController.add(td.UpdateFile(file: _partial(fileId, downloaded)));

  void finish(int fileId, String path) => updatesController.add(
    td.UpdateFile(
      file: _file(
        fileId,
        path: path,
        active: false,
        done: true,
        unique: uniqueIds[fileId] ?? 'u',
      ),
    ),
  );
}

td.File _file(
  int id, {
  required String path,
  required bool active,
  required bool done,
  String unique = 'u',
}) => td.File(
  id: id,
  size: 100,
  expectedSize: 100,
  local: td.LocalFile(
    path: path,
    canBeDownloaded: true,
    canBeDeleted: false,
    isDownloadingActive: active,
    isDownloadingCompleted: done,
    downloadOffset: 0,
    downloadedPrefixSize: done ? 100 : 0,
    downloadedSize: done ? 100 : 0,
  ),
  remote: td.RemoteFile(
    id: 'r',
    uniqueId: unique,
    isUploadingActive: false,
    isUploadingCompleted: false,
    uploadedSize: 0,
  ),
);

td.File _partial(int id, int downloaded) {
  final f = _file(id, path: '', active: true, done: false);
  return td.File(
    id: id,
    size: f.size,
    expectedSize: f.expectedSize,
    local: td.LocalFile(
      path: '',
      canBeDownloaded: true,
      canBeDeleted: false,
      isDownloadingActive: true,
      isDownloadingCompleted: false,
      downloadOffset: 0,
      downloadedPrefixSize: downloaded,
      downloadedSize: downloaded,
    ),
    remote: f.remote,
  );
}

Track _track(int messageId, {int fileId = 10}) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: fileId,
  remoteUniqueId: 'u',
  title: 'Song $messageId',
  artist: 'Artist',
  album: 'Album',
  genre: 'Rock',
  duration: const Duration(minutes: 3),
  fileSize: 100,
  mimeType: 'audio/mpeg',
  fileName: 'song$messageId.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late _FakeTdClient tdClient;
  late DownloadService downloads;
  late Directory tmp;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    tdClient = _FakeTdClient();
    downloads = DownloadService(tdClient, repo, saveDelay: Duration.zero)
      ..start();
    tmp = await Directory.systemTemp.createTemp('dl_test');
  });

  tearDown(() async {
    await repo.close();
    await tmp.delete(recursive: true);
  });

  String makeFile(String name) {
    final f = File('${tmp.path}/$name')..writeAsBytesSync(List.filled(100, 0));
    return f.path;
  }

  test('a stored id for another file is replaced via GetMessage', () async {
    // Stored id 10 now belongs to a profile photo; the audio is file 77.
    final track = _track(1);
    await repo.upsertTracks([track]);
    tdClient.messageFileIds[1] = 77;
    tdClient.uniqueIds[10] = 'photo';
    final result = downloads.ensureLocal(track);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    // The photo is never requested; the fresh id is.
    expect(tdClient.downloadRequests, [77]);
    tdClient.finish(77, makeFile('song.mp3'));
    final done = await result;
    expect(done.localPath, endsWith('song.mp3'));
    expect(done.fileId, 77);
    final row = await repo.trackById(track.id);
    expect(row!.fileId, 77);
    expect(row.localPath, endsWith('song.mp3'));
  });

  test('GetMessage failing falls back to the stored id', () async {
    final track = _track(2, fileId: 20);
    await repo.upsertTracks([track]);
    final result = downloads.ensureLocal(track);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(tdClient.getMessageCalls, [2]);
    expect(tdClient.downloadRequests, [20]);
    tdClient.finish(20, makeFile('b.mp3'));
    expect((await result).localPath, endsWith('b.mp3'));
  });

  test('a wrong file under the stored id is never saved as the path', () async {
    final track = _track(3, fileId: 30);
    await repo.upsertTracks([track]);
    // GetMessage fails, so only the identity check can catch the photo.
    tdClient.uniqueIds[30] = 'photo';
    final result = downloads.ensureLocal(track);
    await expectLater(result, throwsA(isA<TdException>()));
    final row = await repo.trackById(track.id);
    expect(row!.localPath, isNull);
  });

  test('streaming uses the id GetMessage reports', () async {
    final track = _track(4, fileId: 40);
    await repo.upsertTracks([track]);
    tdClient.messageFileIds[4] = 99;
    final file = await downloads.startStreaming(track, offset: 0);
    expect(file.id, 99);
    expect(tdClient.downloadRequests, [99]);
    // Resolved once per session.
    await downloads.startStreaming(track, offset: 0);
    expect(tdClient.getMessageCalls, [4]);
  });

  test('clearNonAudioLocalPaths clears photo paths and keeps songs', () async {
    final names = {
      5: '/x/files/tdlib/profile_photos/1_1.jpg',
      6: '/x/files/tdlib/photos/a.JPEG',
      7: '/x/files/tdlib/thumbnails/b',
      8: '/x/files/tdlib/music/song.mp3',
    };
    for (final e in names.entries) {
      final t = _track(e.key).copyWith(localPath: e.value);
      await repo.upsertTracks([t]);
      await repo.saveDownloadResult(t.id, fileId: 10, localPath: e.value);
    }
    expect(await repo.clearNonAudioLocalPaths(), 3);
    for (final k in [5, 6, 7]) {
      final row = await repo.trackById(Track.makeId(1, k));
      expect(row!.localPath, isNull);
      expect(row.downloadedAt, isNull);
    }
    expect(
      (await repo.trackById(Track.makeId(1, 8)))!.localPath,
      endsWith('song.mp3'),
    );
  });

  // Regression: ensureLocal used `.whenComplete(() => _inFlight.remove(id))`.
  // remove() returns the very future whenComplete produced, and whenComplete
  // waits for a Future returned by its callback, so the future waited for
  // itself and never completed (build-7 "playback never starts after download").
  test('ensureLocal completes after the download finishes', () async {
    final track = _track(1);
    await repo.upsertTracks([track]);
    final result = downloads.ensureLocal(track);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    tdClient.finish(track.fileId, makeFile('a.mp3'));
    final ready = await result.timeout(const Duration(seconds: 5));
    expect(ready.localPath, endsWith('a.mp3'));
  });

  test(
    'a second request joins the running download and also completes',
    () async {
      final track = _track(2);
      await repo.upsertTracks([track]);
      final first = downloads.ensureLocal(track);
      final second = downloads.ensureLocal(track);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      tdClient.finish(track.fileId, makeFile('b.mp3'));
      final results = await Future.wait([first, second])
          .timeout(const Duration(seconds: 5));
      expect(results.map((t) => t.localPath), everyElement(endsWith('b.mp3')));
      expect(tdClient.downloadRequests, [track.fileId]);
    },
  );

  test('two track ids sharing one fileId both complete', () async {
    final a = _track(3, fileId: 77);
    final b = _track(4, fileId: 77);
    await repo.upsertTracks([a, b]);
    final fa = downloads.ensureLocal(a);
    final fb = downloads.ensureLocal(b);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    tdClient.finish(77, makeFile('c.mp3'));
    final results = await Future.wait([fa, fb])
        .timeout(const Duration(seconds: 5));
    expect(results.map((t) => t.id), [a.id, b.id]);
  });

  test(
    'a finished download is forgotten, so a failed one can be retried',
    () async {
      final track = _track(5);
      await repo.upsertTracks([track]);
      final first = downloads.ensureLocal(track);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      tdClient.finish(track.fileId, makeFile('d.mp3'));
      await first.timeout(const Duration(seconds: 5));
      // File removed from disk: a new request must start a new download.
      File('${tmp.path}/d.mp3').deleteSync();
      final again = downloads.ensureLocal(track);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(tdClient.downloadRequests, [track.fileId, track.fileId]);
      tdClient.finish(track.fileId, makeFile('d.mp3'));
      await again.timeout(const Duration(seconds: 5));
    },
  );

  test(
    'identical progress updates emit one event, shared ids both report',
    () async {
      final a = _track(6, fileId: 88);
      final b = _track(7, fileId: 88);
      await repo.upsertTracks([a, b]);
      final events = <DownloadProgress>[];
      final sub = downloads.progress.listen(events.add);
      final fa = downloads.ensureLocal(a);
      final fb = downloads.ensureLocal(b);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      events.clear();
      tdClient.progress(88, 40);
      tdClient.progress(88, 40); // duplicate update
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(events.where((e) => e.trackId == a.id), hasLength(1));
      expect(events.where((e) => e.trackId == b.id), hasLength(1));
      expect(events.every((e) => e.fileId == 88 && !e.completed), isTrue);
      tdClient.finish(88, makeFile('e.mp3'));
      await Future.wait([fa, fb]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        events.where((e) => e.completed).map((e) => e.trackId),
        containsAll([a.id, b.id]),
      );
      await sub.cancel();
    },
  );

  test('a cancelled download clears its progress', () async {
    final track = _track(8, fileId: 99);
    await repo.upsertTracks([track]);
    final events = <DownloadProgress>[];
    final sub = downloads.progress.listen(events.add);
    final f = downloads.ensureLocal(track);
    f.ignore();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    tdClient.progress(99, 30);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // TDLib stops without finishing.
    tdClient.updatesController.add(
      td.UpdateFile(file: _file(99, path: '', active: false, done: false)),
    );
    await expectLater(f, throwsA(anything));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(events.last.completed, isTrue);
    expect(events.last.trackId, track.id);
    await sub.cancel();
  });

  test(
    'DownloadsByFile shows a shared file on every row and clears on end',
    () {
      final c = ProviderContainer(
        overrides: [
          downloadServiceProvider.overrideWithValue(
            DownloadService(_FakeTdClient(), repo),
          ),
        ],
      );
      addTearDown(c.dispose);
      final n = c.read(downloadsByFileProvider.notifier);
      n.apply(const DownloadProgress('1_1', 10, 100, fileId: 5));
      n.apply(const DownloadProgress('2_2', 20, 100, fileId: 6));
      var m = c.read(downloadsByFileProvider);
      expect(m.keys, containsAll([5, 6])); // two downloads at once
      n.apply(const DownloadProgress('1_1', 0, 0, completed: true, fileId: 5));
      m = c.read(downloadsByFileProvider);
      expect(m.keys, [6]);
    },
  );

  test(
    'isStreaming is true while a stream runs and false once it completes',
    () async {
      final track = _track(20, fileId: 200);
      await repo.upsertTracks([track]);
      expect(downloads.isStreaming(track.id), isFalse);
      await downloads.startStreaming(track, offset: 0);
      expect(downloads.isStreaming(track.id), isTrue);
      tdClient.finish(200, makeFile('s20.mp3'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(downloads.isStreaming(track.id), isFalse);
      expect(downloads.isStreaming('unknown_track'), isFalse);
    },
  );

  test(
    'a reused stream with bytes on disk at the offset does not move TDLib',
    () async {
      final track = _track(21, fileId: 210);
      await repo.upsertTracks([track]);
      await downloads.startStreaming(track, offset: 0);
      expect(tdClient.downloadRequests, [210]);
      // The bytes at the seek target are already downloaded.
      tdClient.prefixSizes[210] = 4096;
      final file = await downloads.startStreaming(track, offset: 1024);
      expect(file.id, 210);
      expect(tdClient.downloadRequests, [210]); // no new DownloadFile
      expect(tdClient.getFileCalls, [210]);
      expect(downloads.isStreaming(track.id), isTrue);
    },
  );

  test('a reused stream with nothing on disk at the offset still sends DownloadFile', () async {
    final track = _track(22, fileId: 220);
    await repo.upsertTracks([track]);
    await downloads.startStreaming(track, offset: 0);
    tdClient.prefixSizes[220] = 0;
    await downloads.startStreaming(track, offset: 5000);
    expect(tdClient.downloadRequests, [220, 220]);
    expect(tdClient.getFileCalls, isEmpty);
  });

  test('a finished stream is saved after saveDelay, not immediately', () async {
    final slow = DownloadService(
      tdClient,
      repo,
      saveDelay: const Duration(milliseconds: 200),
    )..start();
    final track = _track(23, fileId: 230);
    await repo.upsertTracks([track]);
    final events = <DownloadProgress>[];
    final sub = slow.progress.listen(events.add);
    await slow.startStreaming(track, offset: 0);
    tdClient.finish(230, makeFile('s23.mp3'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.any((e) => e.completed), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(events.any((e) => e.completed), isTrue);
    await sub.cancel();
  });
}
