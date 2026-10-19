import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int messageId, {String? caption}) => Track(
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
      caption: caption,
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v5'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<String>> columns(Database db) async => [
        for (final r in await db.rawQuery('PRAGMA table_info(tracks)'))
          r['name'] as String,
      ];

  test('a v4 database upgrades to v5 and gains tracks.caption', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([_track(5)]);
    // Pretend it is v4 without the caption column.
    await fresh.database.execute('ALTER TABLE tracks DROP COLUMN caption');
    await fresh.database.execute('PRAGMA user_version = 4');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    expect(await columns(repo.database), contains('caption'));
    expect(
      Sqflite.firstIntValue(await repo.database.rawQuery('PRAGMA user_version')),
      11,
    );
    final kept = await repo.trackById(Track.makeId(1, 5));
    expect(kept, isNotNull);
    expect(kept!.caption, isNull);
  });

  test('a fresh database has the caption column', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'f.db'));
    addTearDown(() => repo.close());
    expect(await columns(repo.database), contains('caption'));
  });
}
