import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as tl;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/storage/cache_manager.dart';
import 'package:tg_music/telegram/caption_service.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/message_delete_service.dart';
import 'package:tg_music/telegram/td_client.dart';

/// Records every TDLib call. Any call that would reach a device song fails
/// the test, because the answers here are only for Telegram songs.
class _RecordingTd extends Fake implements TdClient {
  final calls = <String>[];

  @override
  Future<T> send<T extends tl.TdObject>(
    tl.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(fn.runtimeType.toString());
    if (fn is tl.GetFile || fn is tl.DeleteFile) {
      throw TdException(404, 'FILE_NOT_FOUND');
    }
    throw UnimplementedError('${fn.runtimeType}');
  }
}

class _FakePlayer extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
}

Track _telegram(int n, {int size = 100}) => Track(
      id: '1_$n',
      chatId: 1,
      messageId: n,
      fileId: 1000 + n,
      remoteUniqueId: 'ru$n',
      title: 'Chat song $n',
      duration: Duration.zero,
      fileSize: size,
      mimeType: 'audio/mpeg',
      fileName: 'song$n.mp3',
      dateAdded: DateTime(2024),
    );

/// A device song whose file is [path]. Its size matches the file on disk.
Track _device(int n, String path, {int size = 4, String? caption = ''}) =>
    Track(
      id: Track.makeDeviceId(n),
      chatId: LibraryRepository.deviceChatId,
      messageId: n,
      fileId: 0,
      remoteUniqueId: 'dev:$n',
      title: 'Device song $n',
      duration: const Duration(minutes: 3),
      fileSize: size,
      mimeType: 'audio/mpeg',
      fileName: 'device$n.mp3',
      localPath: path,
      dateAdded: DateTime(2024),
      downloadedAt: DateTime(2024),
      caption: caption,
      source: Track.sourceDevice,
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late SharedPreferences prefs;
  late Directory dir;
  late _RecordingTd td;
  late String devicePath;
  late String telegramPath;
  late Track device;
  late Track chat;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    dir = Directory.systemTemp.createTempSync('device_guard_test');
    td = _RecordingTd();

    // A device song's file, as the user has it on the phone.
    devicePath = '${dir.path}/Music/device1.mp3';
    Directory('${dir.path}/Music').createSync();
    File(devicePath).writeAsBytesSync(List.filled(4, 1));
    device = _device(1, devicePath);

    chat = _telegram(2);
    telegramPath = '${dir.path}/chat2.mp3';
    File(telegramPath).writeAsBytesSync(List.filled(4, 2));

    await repo.upsertTracks([device, chat]);
    await repo.saveDownloadResult(
      chat.id,
      fileId: chat.fileId,
      localPath: telegramPath,
    );
  });

  tearDown(() async {
    await repo.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  CacheManager cache() => CacheManager(
        td,
        repo,
        prefs,
        _FakePlayer(),
        supportDir: () async => dir,
      );

  Future<String?> devicePathInDb() async =>
      (await repo.trackById(device.id))!.localPath;

  group('eviction and cleanup never touch a device file', () {
    test('the cache limit removes the Telegram copy only', () async {
      await cache().setMaxBytes(1);
      await cache().enforceLimit();

      expect(File(telegramPath).existsSync(), isFalse);
      expect(File(devicePath).existsSync(), isTrue);
      expect(await devicePathInDb(), devicePath);
    });

    test('free space on everything keeps the device file and its row', () async {
      await cache().clearAll();

      expect(File(devicePath).existsSync(), isTrue);
      expect(await devicePathInDb(), devicePath);
      expect(File(telegramPath).existsSync(), isFalse);
    });

    test('free space on a chat, and on the device chat id, keeps it', () async {
      await cache().clearChat(LibraryRepository.deviceChatId);
      expect(File(devicePath).existsSync(), isTrue);
      expect(await devicePathInDb(), devicePath);
    });

    test('clearing a device song is a no-op: no file, no row, no TDLib call',
        () async {
      expect(await cache().clearTrack(device), 0);

      expect(File(devicePath).existsSync(), isTrue);
      expect(await devicePathInDb(), devicePath);
      expect(td.calls, isEmpty);
    });

    test('purging a device song from the recycle bin keeps its file and path',
        () async {
      await RecycleBinDao(repo).hide([device.id]);
      await RecycleBinDao(repo).purge([device.id]);
      final row = await repo.trackById(device.id);

      expect(File(devicePath).existsSync(), isTrue);
      expect(row!.localPath, devicePath, reason: 'the path is kept');
      expect(row.isDownloaded, isTrue);
    });

    test('device songs are not in any download list, so nothing evicts them',
        () async {
      final lru = await repo.downloadedTracksLru();
      final downloaded = await repo.downloadedTracks();
      expect(lru.map((t) => t.id), isNot(contains(device.id)));
      expect(downloaded.map((t) => t.id), isNot(contains(device.id)));
      expect(await repo.downloadedBytes(), chat.fileSize);
    });

    test('clearLocalPaths never clears a device song path', () async {
      await repo.clearLocalPaths([device.id, chat.id]);
      expect(await devicePathInDb(), devicePath);
      expect((await repo.trackById(chat.id))!.isDownloaded, isFalse);
    });

    test('the open-time repair leaves device paths alone, even in a photos folder',
        () async {
      final photoLike = '${dir.path}/photos/song.mp3';
      await repo.upsertTracks([_device(3, photoLike)]);
      expect(await repo.clearNonAudioLocalPaths(), 0);
      expect((await repo.trackById(Track.makeDeviceId(3)))!.localPath, photoLike);
    });
  });

  group('downloads, file ids, deletes and captions skip device songs', () {
    test('ensureLocal returns a device song as-is, without asking TDLib',
        () async {
      final service = DownloadService(td, repo);
      // Its file is missing on purpose: a Telegram song would be downloaded.
      final missing = _device(4, '${dir.path}/gone.mp3', size: 1000);
      final got = await service.ensureLocal(missing);
      expect(got.id, missing.id);
      expect(got.localPath, missing.localPath);
      expect(td.calls, isEmpty);
    });

    test('streaming a device song is refused, with no TDLib call', () async {
      final service = DownloadService(td, repo);
      await expectLater(
        service.startStreaming(device, offset: 0),
        throwsStateError,
      );
      expect(td.calls, isEmpty);
    });

    test('a delete from chat never sends a request for a device song', () async {
      final result = await MessageDeleteService(td).deleteFromChat(device);
      expect(result, DeleteResult.notAllowed);
      expect(td.calls, isEmpty);
    });

    test('the caption of a device song is never fetched from Telegram',
        () async {
      final unknown = _device(5, devicePath, caption: null);
      final service = CaptionService(client: td, repo: repo);
      expect(await service.captionFor(unknown), '');
      expect(await service.captionFor(device), '');
      expect(td.calls, isEmpty);
    });

    test('cover loading lists only Telegram songs', () async {
      final missing = await repo.tracksWithoutCover();
      expect(missing.map((t) => t.id), isNot(contains(device.id)));
    });
  });
}
