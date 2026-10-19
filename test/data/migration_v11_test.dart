import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/core/search_text.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int messageId, {String fileName = 'song.mp3'}) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId,
  remoteUniqueId: 'ru_$messageId',
  title: 'Song $messageId',
  artist: 'Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: fileName,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v11'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a v10 database upgrades to v11: file extensions leave the key', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([_track(5, fileName: 'Lost Tapes.flac')]);
    // Pretend it is v10: the key still holds the extension.
    await fresh.database.execute(
      "UPDATE tracks SET search_key = 'song 5' || char(10) || 'lost tapes.flac'",
    );
    await fresh.database.execute('PRAGMA user_version = 10');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    expect(
      Sqflite.firstIntValue(await repo.database.rawQuery('PRAGMA user_version')),
      11,
    );
    final key = await repo.database.rawQuery(
      'SELECT search_key FROM tracks WHERE id = ?',
      [Track.makeId(1, 5)],
    );
    final text = key.single['search_key'] as String;
    expect(text, contains('lost tapes'));
    expect(text, isNot(contains('flac')));
    expect((await repo.search('flac')).songTotal, 0);
    expect((await repo.search('lost tapes')).songTotal, 1);
  });

  test('new and updated songs keep the base name only', () async {
    final repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    addTearDown(() => repo.close());
    await repo.upsertTracks([_track(1, fileName: 'Blue Monday.mp3')]);
    expect((await repo.search('mp3')).songTotal, 0);
    expect((await repo.search('blue monday')).songTotal, 1);
    expect((await repo.search('monday.mp3')).songTotal, 0);

    await repo.database.execute(
      'UPDATE tracks SET file_name = ? WHERE id = ?',
      ['Red.ogg', Track.makeId(1, 1)],
    );
    expect((await repo.search('ogg')).songTotal, 0);
    expect((await repo.search('red')).songTotal, 1);
    expect((await repo.search('monday')).songTotal, 0);
  });

  test('the SQL base name matches SearchText.fileBase', () async {
    final repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    addTearDown(() => repo.close());
    const names = [
      'Song.mp3',
      'a.b.flac',
      'noext',
      'x',
      '.mp3',
      'Vol.2',
      'song.aiff',
      'song.webm',
      'Track 01.m4a',
      'Long name.extension',
      'song.',
      'a.b.c.d.e',
    ];
    for (final name in names) {
      final rows = await repo.database.rawQuery(
        "SELECT ${SearchText.sqlFileBase("'$name'")} AS base",
      );
      expect(rows.single['base'], SearchText.fileBase(name), reason: name);
    }
    expect(SearchText.fileBase('Song.mp3'), 'Song');
    expect(SearchText.fileBase('a.b.flac'), 'a.b');
    expect(SearchText.fileBase('noext'), 'noext');
  });

  test('the migration is idempotent', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final first = await LibraryRepository.open(path: path);
    await first.upsertTracks([_track(2, fileName: 'Idem.mp3')]);
    await first.close();

    final again = await LibraryRepository.open(path: path);
    addTearDown(() => again.close());
    expect((await again.search('idem')).songTotal, 1);
    expect((await again.search('mp3')).songTotal, 0);
  });
}
