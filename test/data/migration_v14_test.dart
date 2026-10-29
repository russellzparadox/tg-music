import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v14'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> schemaVersion(LibraryRepository repo) async =>
      Sqflite.firstIntValue(
        await repo.database.rawQuery('PRAGMA user_version'),
      )!;

  Future<Set<String>> indexNames(LibraryRepository repo) async {
    final rows = await repo.database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index'",
    );
    return {for (final r in rows) r['name'] as String};
  }

  const v14Indexes = {'idx_tracks_date_added', 'idx_plays_time_track'};

  test('a fresh database has the v14 indexes', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'a.db'));
    addTearDown(repo.close);
    expect(await schemaVersion(repo), 15);
    expect(await indexNames(repo), containsAll(v14Indexes));
  });

  test(
    'a v13 database upgrades to v14, keeps its songs and gets the indexes',
    () async {
      final path = p.join(dir.path, 'b.db');
      final fresh = await LibraryRepository.open(path: path);
      await fresh.upsertTracks([
        Track(
          id: Track.makeId(1, 1),
          chatId: 1,
          messageId: 1,
          fileId: 1,
          remoteUniqueId: 'ru_1',
          title: 'Song',
          artist: 'Artist',
          duration: const Duration(minutes: 3),
          fileSize: 1000,
          mimeType: 'audio/mpeg',
          fileName: 'song.mp3',
          dateAdded: DateTime.fromMillisecondsSinceEpoch(1000),
        ),
      ]);
      for (final name in v14Indexes) {
        await fresh.database.execute('DROP INDEX $name');
      }
      await fresh.database.execute('PRAGMA user_version = 13');
      await fresh.close();

      final repo = await LibraryRepository.open(path: path);
      addTearDown(repo.close);
      expect(await schemaVersion(repo), 15);
      expect(await indexNames(repo), containsAll(v14Indexes));
      expect(
        (await repo.database.rawQuery('SELECT COUNT(*) AS n FROM tracks'))
            .first['n'],
        1,
      );
    },
  );

  test('running the v14 step twice is harmless', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'c.db'));
    addTearDown(repo.close);
    await LibraryRepository.upgradeSchema(repo.database, 13);
    await LibraryRepository.upgradeSchema(repo.database, 13);
    expect(await indexNames(repo), containsAll(v14Indexes));
  });
}
