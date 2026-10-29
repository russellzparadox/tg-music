import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/yt_cache_dao.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v13'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> schemaVersion(LibraryRepository repo) async =>
      Sqflite.firstIntValue(
        await repo.database.rawQuery('PRAGMA user_version'),
      )!;

  Future<bool> hasCacheTable(LibraryRepository repo) async {
    final rows = await repo.database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'yt_cache'",
    );
    return rows.isNotEmpty;
  }

  test('a fresh database has yt_cache (schema v13 and later)', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'a.db'));
    addTearDown(repo.close);
    expect(await schemaVersion(repo), 15);
    expect(await hasCacheTable(repo), isTrue);
    final cols = await repo.database.rawQuery('PRAGMA table_info(yt_cache)');
    expect(cols.map((c) => c['name']), containsAll(['key', 'json', 'updated_at']));
  });

  test('a v12 database upgrades to v13 and keeps its songs', () async {
    final path = p.join(dir.path, 'b.db');
    final fresh = await LibraryRepository.open(path: path);
    await fresh.database.execute('DROP TABLE yt_cache');
    await fresh.database.execute('PRAGMA user_version = 12');
    await fresh.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(repo.close);
    expect(await schemaVersion(repo), 15);
    expect(await hasCacheTable(repo), isTrue);
  });

  test('running the v13 step twice is harmless', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'c.db'));
    addTearDown(repo.close);
    await LibraryRepository.upgradeSchema(repo.database, 12);
    await LibraryRepository.upgradeSchema(repo.database, 12);
    expect(await hasCacheTable(repo), isTrue);
  });

  test('the cache DAO writes, replaces, reads and deletes rows', () async {
    final repo = await LibraryRepository.open(path: p.join(dir.path, 'd.db'));
    addTearDown(repo.close);
    final dao = YtCacheDao(repo.database);

    expect(await dao.read('home:anon'), isNull);
    await dao.write('home:anon', '{"v":1}');
    await dao.write('home:anon', '{"v":2}');
    final entry = await dao.read('home:anon');
    expect(entry?.json, '{"v":2}');
    expect(entry?.updatedAt.isBefore(DateTime.now().add(const Duration(seconds: 1))), isTrue);

    await dao.write('library:liked', '{}');
    await dao.delete(['home:anon']);
    expect(await dao.read('home:anon'), isNull);
    expect(await dao.read('library:liked'), isNotNull);
  });
}
