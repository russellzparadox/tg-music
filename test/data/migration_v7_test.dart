import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int messageId) => Track(
      id: Track.makeId(1, messageId),
      chatId: 1,
      messageId: messageId,
      fileId: messageId,
      remoteUniqueId: 'ru_$messageId',
      title: 'Song $messageId',
      duration: const Duration(minutes: 3),
      fileSize: 1000,
      mimeType: 'audio/mpeg',
      fileName: 'song.mp3',
      dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v7'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<String>> columns(Database db) async => [
        for (final r in await db.rawQuery('PRAGMA table_info(tracks)'))
          r['name'] as String,
      ];

  test('a v6 database upgrades to v7: existing rows are Telegram songs',
      () async {
    final path = p.join(dir.path, 'tg_music.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([_track(5)]);
    // Pretend it is v6 without the source column.
    await fresh.database.execute('ALTER TABLE tracks DROP COLUMN source');
    await fresh.database.execute('PRAGMA user_version = 6');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    expect(await columns(repo.database), contains('source'));
    expect(
      Sqflite.firstIntValue(await repo.database.rawQuery('PRAGMA user_version')),
      13,
    );
    final kept = await repo.trackById(Track.makeId(1, 5));
    expect(kept, isNotNull);
    expect(kept!.source, Track.sourceTelegram);
    expect(kept.isDevice, isFalse);
  });

  test('the v7 upgrade is safe to run again when the column exists', () async {
    final path = p.join(dir.path, 'again.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([_track(7)]);
    await fresh.database.execute('PRAGMA user_version = 6');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    expect(await columns(repo.database), contains('source'));
    expect((await repo.trackById(Track.makeId(1, 7)))!.isDevice, isFalse);
  });

  test('a fresh database has the source column, Telegram by default', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'f.db'));
    addTearDown(() => repo.close());
    expect(await columns(repo.database), contains('source'));
    await repo.upsertTracks([_track(9)]);
    expect(
      (await repo.trackById(Track.makeId(1, 9)))!.source,
      Track.sourceTelegram,
    );
  });

  test('Track maps the source both ways, and older maps read as Telegram', () {
    final device = Track(
      id: Track.makeDeviceId(42),
      chatId: LibraryRepository.deviceChatId,
      messageId: 42,
      fileId: 0,
      remoteUniqueId: 'dev:42',
      title: 'Local',
      duration: const Duration(minutes: 3),
      fileSize: 10,
      mimeType: 'audio/mpeg',
      fileName: 'local.mp3',
      localPath: '/sdcard/Music/local.mp3',
      dateAdded: DateTime.fromMillisecondsSinceEpoch(1),
      source: Track.sourceDevice,
    );
    expect(device.id, 'dev_42');
    expect(device.isDevice, isTrue);
    final back = Track.fromMap(device.toMap());
    expect(back.isDevice, isTrue);
    expect(back.source, Track.sourceDevice);
    expect(device.copyWith(title: 'x').isDevice, isTrue);

    final legacy = _track(3).toMap()..remove('source');
    expect(Track.fromMap(legacy).source, Track.sourceTelegram);
  });
}
