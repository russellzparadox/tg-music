import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int messageId, {String artist = 'Artist'}) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId,
  remoteUniqueId: 'ru_$messageId',
  title: 'Song $messageId',
  artist: artist,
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
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v10'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<String>> columns(Database db) async => [
    for (final r in await db.rawQuery('PRAGMA table_info(tracks)'))
      r['name'] as String,
  ];

  test('a v9 database upgrades to v12: search keys are backfilled', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([_track(5, artist: 'علی')]);
    // Pretend it is v9: no search key, no triggers.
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
    expect(await columns(repo.database), contains('search_key'));
    expect(
      Sqflite.firstIntValue(
        await repo.database.rawQuery('PRAGMA user_version'),
      ),
      13,
    );
    await repo.ensureSearchKeys();
    final key = await repo.database.rawQuery(
      'SELECT search_key FROM tracks WHERE id = ?',
      [Track.makeId(1, 5)],
    );
    expect(key.single['search_key'] as String, contains('song 5'));
    expect(key.single['search_key'] as String, contains('علی'));
    expect((await repo.search('علي')).songTotal, 1);
  });

  test('the migration is idempotent and the triggers keep working', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final first = await LibraryRepository.open(path: path);
    await first.upsertTracks([_track(1)]);
    await first.close();

    // Running the upgrade again on a current database changes nothing.
    final again = await LibraryRepository.open(path: path);
    addTearDown(() => again.close());
    expect((await again.search('song 1')).songTotal, 1);
    await again.upsertTracks([_track(2, artist: 'Newcomer')]);
    expect((await again.search('newcomer')).songTotal, 1);
  });
}
