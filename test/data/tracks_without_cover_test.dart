import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';

Track makeTrack(int messageId) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId * 10,
  remoteUniqueId: 'ru_1_$messageId',
  title: 'Song $messageId',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'Song $messageId.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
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

  tearDown(() async {
    await repo.close();
  });

  test(
    'returns visible tracks with no cover, and skips covered ones',
    () async {
      await repo.upsertTracks([for (var i = 1; i <= 4; i++) makeTrack(i)]);
      await repo.setCoverPathIfEmpty(Track.makeId(1, 2), '/covers/2.jpg');

      final missing = await repo.tracksWithoutCover();

      expect(missing.map((t) => t.messageId), [1, 3, 4]);
      expect(missing.first.title, 'Song 1');
    },
  );

  test('a track with an empty cover path still counts as missing', () async {
    await repo.upsertTracks([makeTrack(1)]);
    await repo.database.update(
      'tracks',
      {'cover_path': ''},
      where: 'message_id = ?',
      whereArgs: [1],
    );

    final missing = await repo.tracksWithoutCover();

    expect(missing.map((t) => t.messageId), [1]);
  });

  test('recycle-bin tracks and purged tombstones are excluded', () async {
    await repo.upsertTracks([for (var i = 1; i <= 3; i++) makeTrack(i)]);
    final bin = RecycleBinDao(repo);
    await bin.hide([Track.makeId(1, 1)]);
    await bin.hide([Track.makeId(1, 2)]);
    await bin.purge([Track.makeId(1, 2)]);

    final missing = await repo.tracksWithoutCover();

    expect(missing.map((t) => t.messageId), [3]);
  });
}
