import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/search_history_dao.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late SearchHistoryDao dao;
  late int clock;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    clock = 1000;
    dao = SearchHistoryDao(
      repo,
      now: () => DateTime.fromMillisecondsSinceEpoch(clock += 10),
    );
  });

  tearDown(() => repo.close());

  test('recent is newest first and honours the limit', () async {
    await dao.record('alpha');
    await dao.record('beta');
    await dao.record('gamma');
    expect(await dao.recent(), ['gamma', 'beta', 'alpha']);
    expect(await dao.recent(limit: 2), ['gamma', 'beta']);
  });

  test('record trims and ignores queries shorter than 2 characters', () async {
    await dao.record('  queen  ');
    await dao.record('a');
    await dao.record('   ');
    await dao.record(' b ');
    expect(await dao.recent(), ['queen']);
  });

  test(
    'record dedupes case-insensitively, keeping the latest casing on top',
    () async {
      await dao.record('Queen');
      await dao.record('abba');
      await dao.record('queen ');
      expect(await dao.recent(), ['queen', 'abba']);
      await dao.record('QUEEN');
      expect(await dao.recent(), ['QUEEN', 'abba']);
    },
  );

  test('keeps only the newest 30', () async {
    for (var i = 0; i < 35; i++) {
      await dao.record('query $i');
    }
    final all = await dao.recent(limit: 100);
    expect(all.length, SearchHistoryDao.maxEntries);
    expect(all.first, 'query 34');
    expect(all.last, 'query 5');
  });

  test('remove ignores case; clear empties the table', () async {
    await dao.record('Queen');
    await dao.record('abba');
    await dao.remove('queen');
    expect(await dao.recent(), ['abba']);
    await dao.record('cher');
    await dao.clear();
    expect(await dao.recent(), isEmpty);
  });
}
