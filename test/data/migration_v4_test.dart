import 'package:sqflite/sqflite.dart' show Sqflite;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v4'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<String>> columns(Database db) async => [
    for (final r in await db.rawQuery('PRAGMA table_info(track_analysis)'))
      r['name'] as String,
  ];

  test('a v3 database upgrades to v4 and gains track_analysis', () async {
    final path = p.join(dir.path, 'tg_music.db');
    // Create a current database, then pretend it is v3 without the new table.
    final fresh = await LibraryRepository.open(path: path);
    await fresh.database.execute('DROP TABLE track_analysis');
    await fresh.database.insert('source_chats', {
      'chat_id': 7,
      'title': 'Kept',
    });
    await fresh.database.execute('PRAGMA user_version = 3');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    final db = repo.database;
    expect(
      await columns(db),
      containsAll(['track_id', 'json', 'analyzed_at', 'version']),
    );
    expect((await repo.sourceChats()).single.title, 'Kept');
    expect(Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')), 11);
  });

  test('a fresh database has track_analysis', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'f.db'));
    addTearDown(() => repo.close());
    expect(await columns(repo.database), contains('json'));
  });
}
