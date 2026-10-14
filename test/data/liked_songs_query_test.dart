import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';

/// Liked songs is [LibraryRepository.likedTracks]. These tests pin what it
/// returns: favorites only, hidden tracks excluded, one row per song, and the
/// order (most recently liked first).
Track copy(
  int chatId,
  int messageId, {
  String remoteId = 'ru_song',
  String title = 'Song',
  int date = 1000,
}) => Track(
  id: Track.makeId(chatId, messageId),
  chatId: chatId,
  messageId: messageId,
  fileId: messageId * 10,
  remoteUniqueId: remoteId,
  title: title,
  artist: 'Artist',
  album: 'Album',
  genre: 'Rock',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(date),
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

  test('returns only favorite tracks', () async {
    await repo.upsertTracks([
      copy(1, 10, remoteId: 'a', title: 'Alpha'),
      copy(1, 11, remoteId: 'b', title: 'Beta'),
    ]);
    await repo.setFavorite(Track.makeId(1, 11), true);

    final songs = await repo.likedTracks();
    expect(songs.map((t) => t.title), ['Beta']);
  });

  test('a hidden (recycle bin) favorite is excluded', () async {
    await repo.upsertTracks([
      copy(1, 10, remoteId: 'a', title: 'Alpha'),
      copy(1, 11, remoteId: 'b', title: 'Beta'),
    ]);
    await repo.setFavorite(Track.makeId(1, 10), true);
    await repo.setFavorite(Track.makeId(1, 11), true);
    await RecycleBinDao(repo).hide([Track.makeId(1, 11)]);

    final songs = await repo.likedTracks();
    expect(songs.map((t) => t.title), ['Alpha']);
  });

  test('duplicate copies of a liked song collapse to one row', () async {
    await repo.upsertTracks([
      copy(1, 10, date: 1000),
      copy(2, 20, date: 2000),
    ]);
    // Both copies are liked (setFavorite marks all of them). The earliest
    // added copy represents the song.
    await repo.setFavorite(Track.makeId(2, 20), true);

    final songs = await repo.likedTracks();
    expect(songs, hasLength(1));
    expect(songs.single.id, Track.makeId(1, 10));
  });

  test('a copy liked on its own still represents the song', () async {
    await repo.upsertTracks([
      copy(1, 10, date: 1000),
      copy(2, 20, date: 2000),
    ]);
    // Only the second copy is liked (raw write): the filter applies before
    // the collapse, so that copy is the one listed.
    await repo.database.update(
      'tracks',
      {'favorite': 1, 'favorited_at': 5},
      where: 'id = ?',
      whereArgs: [Track.makeId(2, 20)],
    );

    final songs = await repo.likedTracks();
    expect(songs, hasLength(1));
    expect(songs.single.id, Track.makeId(2, 20));
  });

  test('setFavorite applies to every copy of the song, and unlikes all', () async {
    await repo.upsertTracks([
      copy(1, 10, remoteId: 'same', date: 1000),
      copy(2, 20, remoteId: 'same', date: 2000),
      copy(1, 30, remoteId: 'other', date: 3000),
    ]);

    await repo.setFavorite(Track.makeId(2, 20), true);
    final rows = await repo.database.query('tracks',
        columns: ['id', 'favorite', 'favorited_at'], orderBy: 'id');
    final byId = {for (final r in rows) r['id'] as String: r};
    expect(byId[Track.makeId(1, 10)]!['favorite'], 1);
    expect(byId[Track.makeId(2, 20)]!['favorite'], 1);
    expect(byId[Track.makeId(1, 30)]!['favorite'], 0);
    expect(byId[Track.makeId(1, 10)]!['favorited_at'],
        byId[Track.makeId(2, 20)]!['favorited_at']);
    expect(byId[Track.makeId(1, 10)]!['favorited_at'], isNotNull);

    await repo.setFavorite(Track.makeId(1, 10), false);
    final after = await repo.database.query('tracks',
        columns: ['favorite', 'favorited_at'],
        where: 'favorite = 1 OR favorited_at IS NOT NULL');
    expect(after, isEmpty);
  });

  test('most recently liked first; likes without a time go last, by title',
      () async {
    await repo.upsertTracks([
      copy(1, 10, remoteId: 'a', title: 'Zulu'),
      copy(1, 11, remoteId: 'b', title: 'alpha'),
      copy(1, 12, remoteId: 'c', title: 'Mike'),
      copy(1, 13, remoteId: 'd', title: 'Bravo'),
    ]);
    await repo.setFavorite(Track.makeId(1, 10), true);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.setFavorite(Track.makeId(1, 11), true);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.setFavorite(Track.makeId(1, 12), true);
    // Liked before favorited_at existed: no time, sorts after the timed ones.
    await repo.database.update(
      'tracks',
      {'favorite': 1, 'favorited_at': null},
      where: 'id = ?',
      whereArgs: [Track.makeId(1, 13)],
    );

    final songs = await repo.likedTracks();
    expect(songs.map((t) => t.title), ['Mike', 'alpha', 'Zulu', 'Bravo']);
  });
}
