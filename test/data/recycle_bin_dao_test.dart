import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';

Track _track(int n) => Track(
      id: '1_$n',
      chatId: 1,
      messageId: n,
      fileId: n,
      remoteUniqueId: 'ru_$n',
      title: 'Song $n',
      duration: const Duration(minutes: 3),
      fileSize: 1,
      mimeType: 'audio/mpeg',
      fileName: '$n.mp3',
      dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late RecycleBinDao bin;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    bin = RecycleBinDao(repo);
    await repo.upsertTracks([for (var i = 1; i <= 3; i++) _track(i)]);
  });

  tearDown(() => repo.close());

  test('hide removes tracks from the library; restore brings them back',
      () async {
    await bin.hide(['1_1', '1_2']);
    expect((await repo.tracks(const LibraryQuery())).map((t) => t.id), ['1_3']);

    await bin.restore(['1_1']);
    expect((await repo.tracks(const LibraryQuery())).map((t) => t.id),
        containsAll(['1_1', '1_3']));
  });

  test('hiddenTracks lists the hidden ones, most recently hidden first',
      () async {
    await bin.hide(['1_1']);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await bin.hide(['1_3']);
    expect((await bin.hiddenTracks()).map((t) => t.id), ['1_3', '1_1']);

    // Hiding again keeps the original time.
    await bin.hide(['1_1']);
    expect((await bin.hiddenTracks()).map((t) => t.id), ['1_3', '1_1']);
  });

  test('every change notifies the repository', () async {
    var notified = 0;
    final sub = repo.changes.listen((_) => notified++);
    await bin.hide(['1_1']);
    await Future<void>.delayed(Duration.zero);
    expect(notified, greaterThan(0));
    final before = notified;
    await bin.restore(['1_1']);
    await Future<void>.delayed(Duration.zero);
    expect(notified, greaterThan(before));
    await sub.cancel();
  });

  test('removeRows deletes the track with playlist, lyrics and export rows, keeps plays',
      () async {
    final db = repo.database;
    await db.insert('playlists', {'id': 1, 'name': 'P', 'created_at': 1, 'updated_at': 1});
    await db.insert('playlist_tracks',
        {'playlist_id': 1, 'track_id': '1_1', 'position': 0, 'added_at': 1});
    await db.insert('lyrics', {
      'track_id': '1_1', 'source': 'x', 'plain': 'p', 'instrumental': 0, 'fetched_at': 1,
    });
    await db.insert('track_exports', {
      'track_id': '1_1', 'uri': 'u', 'relative_path': 'r', 'exported_at': 1,
    });
    await repo.recordPlay(PlayEvent(
        trackId: '1_1', playedAt: DateTime(2026), listenedMs: 1, completed: false));

    await bin.removeRows(['1_1']);

    expect(await repo.trackById('1_1'), isNull);
    expect(await db.query('playlist_tracks'), isEmpty);
    expect(await db.query('lyrics'), isEmpty);
    expect(await db.query('track_exports'), isEmpty);
    expect(await db.query('plays'), hasLength(1));
    expect(await repo.trackById('1_2'), isNotNull);
  });
}
