import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track t(int i, {String? remote}) => Track(
  id: Track.makeId(1, i),
  chatId: 1,
  messageId: i,
  fileId: i,
  remoteUniqueId: remote ?? 'r$i',
  title: 'Song $i',
  artist: 'A${i % 50}',
  album: 'B${i % 70}',
  genre: 'Rock',
  duration: const Duration(minutes: 3),
  fileSize: 1000 + i,
  mimeType: 'audio/mpeg',
  fileName: 'f$i.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 + i),
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
  });
  tearDown(() => repo.close());

  test(
    'a like notifies only favoriteChanges, never the global changes',
    () async {
      await repo.upsertTracks([t(1), t(2)]);
      var global = 0, fav = 0;
      repo.changes.listen((_) => global++);
      repo.favoriteChanges.listen((_) => fav++);

      await repo.setFavorite(t(1).id, true);
      await repo.setFavorite(t(1).id, false);
      await Future<void>.delayed(Duration.zero);

      expect(fav, 2);
      expect(global, 0, reason: 'home, stats, storage, sync must not requery');
    },
  );

  test(
    'likes every copy of a song, keyed and unkeyed, ordered by liked time',
    () async {
      await repo.upsertTracks([
        t(1, remote: 'same'),
        Track.fromMap({...t(2, remote: 'same').toMap()}).copyWith(),
        t(3, remote: ''),
        t(4, remote: ''),
      ]);
      // Make 3 and 4 distinct songs without a remote id, and 2 a copy of 1.
      await repo.setFavorite(t(1).id, true);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await repo.setFavorite(t(3).id, true);

      expect((await repo.trackById(t(2).id))!.favorite, isTrue);
      expect((await repo.trackById(t(4).id))!.favorite, isFalse);
      final liked = await repo.likedTracks();
      expect(liked.map((e) => e.title), ['Song 3', 'Song 1']);

      await repo.setFavorite(t(2).id, false);
      expect((await repo.trackById(t(1).id))!.favorite, isFalse);
    },
  );

  test('unknown id is a no-op and emits nothing', () async {
    var fav = 0;
    repo.favoriteChanges.listen((_) => fav++);
    await repo.setFavorite('nope', true);
    await Future<void>.delayed(Duration.zero);
    expect(fav, 0);
  });

  test('toggle stays fast on a 5000-track library', () async {
    await repo.upsertTracks([for (var i = 1; i <= 5000; i++) t(i)]);
    final sw = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      await repo.setFavorite(t(2000 + i).id, true);
    }
    expect(sw.elapsedMilliseconds / 20, lessThan(25));
    expect((await repo.likedTracks()).length, 20);
  });
}
