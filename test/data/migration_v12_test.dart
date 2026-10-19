import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(
  int messageId, {
  String title = 'Song',
  String artist = 'Artist',
  String fileName = 'song.mp3',
}) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId,
  remoteUniqueId: 'ru_$messageId',
  title: title,
  artist: artist,
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: fileName,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

/// The schema v10 and v11 triggers: they build the key in SQL with nested
/// REPLACE calls, which Android's SQLite cannot compile.
const _legacyInsertTrigger = '''
CREATE TRIGGER tracks_search_key_insert AFTER INSERT ON tracks
BEGIN
  UPDATE tracks SET search_key = LOWER(REPLACE(REPLACE(REPLACE(
    NEW.title || char(10) || NEW.artist, 'ي', 'ی'), 'ك', 'ک'), '‌', ''))
  WHERE id = NEW.id;
END
''';

const _legacyUpdateTrigger = '''
CREATE TRIGGER tracks_search_key_update AFTER UPDATE OF title, artist ON tracks
BEGIN
  UPDATE tracks SET search_key = LOWER(REPLACE(REPLACE(REPLACE(
    NEW.title || char(10) || NEW.artist, 'ي', 'ی'), 'ك', 'ک'), '‌', ''))
  WHERE id = NEW.id;
END
''';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v12'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> schemaVersion(LibraryRepository repo) async =>
      Sqflite.firstIntValue(
        await repo.database.rawQuery('PRAGMA user_version'),
      )!;

  /// Trigger name -> SQL, for every trigger on tracks.
  Future<Map<String, String>> triggers(LibraryRepository repo) async {
    final rows = await repo.database.rawQuery(
      "SELECT name, sql FROM sqlite_master WHERE type = 'trigger'",
    );
    return {for (final r in rows) r['name'] as String: r['sql'] as String};
  }

  void expectSimpleTriggers(Map<String, String> found) {
    expect(
      found.keys,
      unorderedEquals([
        'tracks_search_dirty_insert',
        'tracks_search_dirty_update',
      ]),
    );
    for (final sql in found.values) {
      expect(sql.toUpperCase(), isNot(contains('REPLACE(')));
    }
  }

  test('a v9 database upgrades to v12: keys are built in Dart', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([
      _track(
        5,
        title: 'Blue Monday',
        artist: 'علی',
        fileName: 'Blue Monday.mp3',
      ),
    ]);
    // Pretend it is v9: no search key column and no search triggers.
    await fresh.database.execute(
      'DROP TRIGGER IF EXISTS tracks_search_dirty_insert',
    );
    await fresh.database.execute(
      'DROP TRIGGER IF EXISTS tracks_search_dirty_update',
    );
    await fresh.database.execute('ALTER TABLE tracks DROP COLUMN search_key');
    await fresh.database.execute('PRAGMA user_version = 9');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    expect(await schemaVersion(repo), 12);
    expectSimpleTriggers(await triggers(repo));

    await repo.ensureSearchKeys();
    final key = await repo.database.rawQuery(
      'SELECT search_key FROM tracks WHERE id = ?',
      [Track.makeId(1, 5)],
    );
    final text = key.single['search_key'] as String;
    expect(text, contains('blue monday'));
    expect(text, contains('علی'));
    expect(text, isNot(contains('mp3')));
    expect((await repo.search('علي')).songTotal, 1);
    expect((await repo.search('mp3')).songTotal, 0);
  });

  test('a v11 database with the old nested triggers upgrades to v12', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([_track(1, title: 'Plain Song')]);
    await fresh.database.execute(
      'DROP TRIGGER IF EXISTS tracks_search_dirty_insert',
    );
    await fresh.database.execute(
      'DROP TRIGGER IF EXISTS tracks_search_dirty_update',
    );
    await fresh.database.execute(_legacyInsertTrigger);
    await fresh.database.execute(_legacyUpdateTrigger);
    await fresh.database.execute('PRAGMA user_version = 11');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    expect(await schemaVersion(repo), 12);
    expectSimpleTriggers(await triggers(repo));

    // The old key was rebuilt, and the new triggers keep it current.
    expect((await repo.search('plain song')).songTotal, 1);
    await repo.upsertTracks([_track(2, title: 'Nested Title', artist: 'یک')]);
    expect((await repo.search('nested title')).songTotal, 1);
    expect((await repo.search('یک')).songTotal, 1);
  });

  test(
    'a fresh install creates the simple triggers and no nested ones',
    () async {
      final repo = await LibraryRepository.open(path: inMemoryDatabasePath);
      addTearDown(() => repo.close());
      expect(await schemaVersion(repo), 12);
      expectSimpleTriggers(await triggers(repo));

      await repo.upsertTracks([
        _track(1, title: 'Fresh Start', fileName: 'Fresh Start.flac'),
      ]);
      expect((await repo.search('fresh start')).songTotal, 1);
      expect((await repo.search('flac')).songTotal, 0);
    },
  );

  test('a title change marks the key dirty and search follows it', () async {
    final repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    addTearDown(() => repo.close());
    await repo.upsertTracks([_track(1, title: 'Old Name')]);
    expect((await repo.search('old name')).songTotal, 1);

    await repo.database.execute('UPDATE tracks SET title = ? WHERE id = ?', [
      'New Name',
      Track.makeId(1, 1),
    ]);
    expect((await repo.search('old name')).songTotal, 0);
    expect((await repo.search('new name')).songTotal, 1);
  });

  test('ensureSearchKeys fills every dirty row, in batches', () async {
    final repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    addTearDown(() => repo.close());
    await repo.upsertTracks([
      for (var i = 1; i <= 1200; i++) _track(i, title: 'Song $i'),
    ]);
    await repo.ensureSearchKeys();

    // Mark everything dirty, as the v12 upgrade does.
    await repo.database.execute("UPDATE tracks SET search_key = ''");
    await repo.ensureSearchKeys();
    final dirty = await repo.database.rawQuery(
      "SELECT COUNT(*) AS n FROM tracks WHERE search_key = ''",
    );
    expect(dirty.single['n'], 0);
    expect((await repo.search('song 1199')).songTotal, 1);
    expect((await repo.search('song')).songTotal, 1200);
  });
}
