import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v15'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> schemaVersion(LibraryRepository repo) async =>
      Sqflite.firstIntValue(
        await repo.database.rawQuery('PRAGMA user_version'),
      )!;

  Future<bool> hasSmartTable(LibraryRepository repo) async {
    final rows = await repo.database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'smart_playlists'",
    );
    return rows.isNotEmpty;
  }

  test('a fresh database has the smart_playlists table', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'a.db'));
    addTearDown(repo.close);
    expect(await schemaVersion(repo), 15);
    expect(await hasSmartTable(repo), isTrue);
    final columns = await repo.database.rawQuery(
      'PRAGMA table_info(smart_playlists)',
    );
    expect(columns.map((c) => c['name']), [
      'id',
      'name',
      'rules_json',
      'sort',
      'limit',
      'created_at',
    ]);
  });

  test('a v14 database upgrades to v15 and keeps its playlists', () async {
    final path = p.join(dir.path, 'b.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.database.execute('DROP TABLE smart_playlists');
    await fresh.database.insert('playlists', {
      'name': 'Keep me',
      'created_at': 1,
      'updated_at': 1,
    });
    await fresh.database.execute('PRAGMA user_version = 14');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(repo.close);
    expect(await schemaVersion(repo), 15);
    expect(await hasSmartTable(repo), isTrue);
    final rows = await repo.database.rawQuery('SELECT name FROM playlists');
    expect(rows.single['name'], 'Keep me');
  });

  test('running the v15 step twice is harmless', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'c.db'));
    addTearDown(repo.close);
    await LibraryRepository.upgradeSchema(repo.database, 14);
    await LibraryRepository.upgradeSchema(repo.database, 14);
    expect(await hasSmartTable(repo), isTrue);
  });
}
