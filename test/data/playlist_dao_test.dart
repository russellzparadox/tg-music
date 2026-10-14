import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';

Track _track(int messageId, {String? cover}) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId * 10,
  remoteUniqueId: 'ru_1_$messageId',
  title: 'Song $messageId',
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'Song $messageId.mp3',
  coverPath: cover,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

String _id(int messageId) => Track.makeId(1, messageId);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late PlaylistDao dao;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = PlaylistDao(repo);
    await repo.upsertTracks([for (var i = 1; i <= 5; i++) _track(i)]);
  });

  tearDown(() async {
    await repo.close();
  });

  Future<List<int>> order(int playlistId) async => [
    for (final t in await dao.tracks(playlistId)) t.messageId,
  ];

  /// Every stored member in position order, hidden ones included.
  Future<List<int>> stored(int playlistId) async {
    final rows = await repo.database.rawQuery(
      'SELECT t.message_id FROM playlist_tracks pt '
      'JOIN tracks t ON t.id = pt.track_id '
      'WHERE pt.playlist_id = ? ORDER BY pt.position',
      [playlistId],
    );
    return [for (final r in rows) r['message_id'] as int];
  }

  Future<List<int>> positions(int playlistId) async {
    final rows = await repo.database.query(
      'playlist_tracks',
      columns: ['position'],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      orderBy: 'position',
    );
    return [for (final r in rows) r['position'] as int];
  }

  test('create trims the name, rejects empty and allows duplicates', () async {
    final a = await dao.create('  Road Trip  ');
    expect(a.name, 'Road Trip');
    expect(a.trackCount, 0);
    final b = await dao.create('Road Trip');
    expect(b.id, isNot(a.id));
    expect(() => dao.create('   '), throwsArgumentError);
    expect((await dao.playlists()).map((p) => p.name), [
      'Road Trip',
      'Road Trip',
    ]);
  });

  test(
    'rename changes the name; delete removes playlist and memberships',
    () async {
      final p = await dao.create('Old');
      await dao.addTracks(p.id, [_id(1), _id(2)]);
      await dao.rename(p.id, ' New ');
      expect((await dao.playlists()).single.name, 'New');

      await dao.delete(p.id);
      expect(await dao.playlists(), isEmpty);
      final leftover = await repo.database.rawQuery(
        'SELECT COUNT(*) AS c FROM playlist_tracks',
      );
      expect(leftover.single['c'], 0);
      // The songs themselves stay in the library.
      expect(await repo.trackById(_id(1)), isNotNull);
    },
  );

  test(
    'addTracks keeps the given order and skips songs already present',
    () async {
      final p = await dao.create('Mix');
      expect(await dao.addTracks(p.id, [_id(1), _id(2)]), 2);
      expect(await dao.addTracks(p.id, [_id(2), _id(3), _id(3)]), 1);
      expect(await order(p.id), [1, 2, 3]);
      expect(await positions(p.id), [0, 1, 2]);
      expect((await dao.playlists()).single.trackCount, 3);
    },
  );

  test('removeTrack renumbers positions densely', () async {
    final p = await dao.create('Mix');
    await dao.addTracks(p.id, [for (var i = 1; i <= 4; i++) _id(i)]);
    await dao.removeTrack(p.id, _id(2));
    expect(await order(p.id), [1, 3, 4]);
    expect(await positions(p.id), [0, 1, 2]);
  });

  test('reorder moves down and up with the ReorderableListView convention', () async {
    final p = await dao.create('Mix');
    await dao.addTracks(p.id, [for (var i = 1; i <= 4; i++) _id(i)]);

    // Drag the first item to just after the third (newIndex 3 before removal).
    await dao.reorder(p.id, 0, 3);
    expect(await order(p.id), [2, 3, 1, 4]);

    // Drag the last item to the top.
    await dao.reorder(p.id, 3, 0);
    expect(await order(p.id), [4, 2, 3, 1]);
    expect(await positions(p.id), [0, 1, 2, 3]);

    // A no-op drop changes nothing.
    await dao.reorder(p.id, 1, 1);
    await dao.reorder(p.id, 1, 2);
    expect(await order(p.id), [4, 2, 3, 1]);
  });

  test('reorder counts visible members; a hidden member keeps its slot',
      () async {
    final p = await dao.create('Mix');
    await dao.addTracks(p.id, [for (var i = 1; i <= 5; i++) _id(i)]);
    await RecycleBinDao(repo).hide([_id(2)]);

    // Stored order is 1,2,3,4,5 but the list shows 1,3,4,5. Drag the first
    // visible item to just after 4 (index 3 before the removal).
    await dao.reorder(p.id, 0, 3);
    expect(await order(p.id), [3, 4, 1, 5]);
    expect(await stored(p.id), [3, 2, 4, 1, 5]);
    expect(await positions(p.id), [0, 1, 2, 3, 4]);

    // Drag the last visible item (index 3) to the top.
    await dao.reorder(p.id, 3, 0);
    expect(await order(p.id), [5, 3, 4, 1]);
    expect(await stored(p.id), [5, 2, 3, 4, 1]);

    // Only four items are visible, so index 4 is out of range: no change.
    await dao.reorder(p.id, 4, 0);
    expect(await stored(p.id), [5, 2, 3, 4, 1]);

    // Once the track is back, it reappears where it was stored.
    await RecycleBinDao(repo).restore([_id(2)]);
    expect(await order(p.id), [5, 2, 3, 4, 1]);
  });

  test('members whose track row is gone are omitted and not counted', () async {
    final p = await dao.create('Mix');
    await dao.addTracks(p.id, [_id(1), '9_9']);
    expect(await order(p.id), [1]);
    expect((await dao.playlists()).single.trackCount, 1);
  });

  test('playlistsContaining lists every playlist holding the track', () async {
    final a = await dao.create('A');
    final b = await dao.create('B');
    await dao.create('C');
    await dao.addTracks(a.id, [_id(1)]);
    await dao.addTracks(b.id, [_id(1), _id(2)]);
    expect(await dao.playlistsContaining(_id(1)), {a.id, b.id});
    expect(await dao.playlistsContaining(_id(2)), {b.id});
    expect(await dao.playlistsContaining(_id(5)), isEmpty);
  });

  test(
    'playlists() exposes up to four cover paths in playlist order',
    () async {
      await repo.upsertTracks([
        for (var i = 6; i <= 9; i++) _track(i, cover: '/covers/$i.jpg'),
      ]);
      final p = await dao.create('Covers');
      await dao.addTracks(p.id, [_id(1), for (var i = 6; i <= 9; i++) _id(i)]);
      expect((await dao.playlists()).single.coverPaths, [
        '/covers/6.jpg',
        '/covers/7.jpg',
        '/covers/8.jpg',
        '/covers/9.jpg',
      ]);
    },
  );
}
