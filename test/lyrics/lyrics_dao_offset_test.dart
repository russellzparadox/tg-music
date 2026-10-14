import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/lyrics_dao.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late LyricsDao dao;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = LyricsDao(repo);
  });

  tearDown(() => repo.close());

  LyricsRow row(String source, {String? synced}) => LyricsRow(
    trackId: 't1',
    source: source,
    syncedLrc: synced,
    fetchedAt: DateTime(2026, 6, 1),
  );

  test('offset is 0 when there is no row', () async {
    expect(await dao.offsetMs('t1'), 0);
    expect(await dao.get('t1'), isNull);
  });

  test(
    'setting an offset with no row inserts an expired placeholder',
    () async {
      await dao.setOffsetMs('t1', 1500);

      expect(await dao.offsetMs('t1'), 1500);
      final r = (await dao.get('t1'))!;
      expect(r.source, 'none');
      expect(r.fetchedAt.millisecondsSinceEpoch, 0);
      expect(r.offsetMs, 1500);
    },
  );

  test('setting 0 with no row writes nothing', () async {
    await dao.setOffsetMs('t1', 0);
    expect(await dao.get('t1'), isNull);
  });

  test('setting 0 removes the placeholder', () async {
    await dao.setOffsetMs('t1', 500);
    await dao.setOffsetMs('t1', 0);
    expect(await dao.get('t1'), isNull);
  });

  test('updates an existing row and keeps it at 0', () async {
    await dao.put(row('lrclib', synced: '[00:01.00]hi'));
    await dao.setOffsetMs('t1', -2000);
    expect(await dao.offsetMs('t1'), -2000);

    await dao.setOffsetMs('t1', 0);
    final r = (await dao.get('t1'))!;
    expect(r.source, 'lrclib');
    expect(r.offsetMs, 0);
  });

  test('clamps to +-30 s', () async {
    await dao.setOffsetMs('t1', 45000);
    expect(await dao.offsetMs('t1'), 30000);
    await dao.setOffsetMs('t1', -99999);
    expect(await dao.offsetMs('t1'), -30000);
  });

  test('put (a lyrics refresh) preserves the offset', () async {
    await dao.put(row('lrclib', synced: '[00:01.00]old'));
    await dao.setOffsetMs('t1', 1500);

    await dao.put(row('embedded', synced: '[00:02.00]new'));

    final r = (await dao.get('t1'))!;
    expect(r.source, 'embedded');
    expect(r.syncedLrc, '[00:02.00]new');
    expect(r.offsetMs, 1500);
  });

  test('put over a placeholder keeps the offset', () async {
    await dao.setOffsetMs('t1', 1000);
    await dao.put(row('lrclib', synced: '[00:01.00]hi'));

    final r = (await dao.get('t1'))!;
    expect(r.source, 'lrclib');
    expect(r.offsetMs, 1000);
  });
}
