import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';

/// Liked songs is `tracks(LibraryQuery(favoritesOnly: true))`. These tests pin
/// what that query returns: favorites only, hidden tracks excluded, and one
/// row per song (the Songs list's collapse).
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

  const liked = LibraryQuery(favoritesOnly: true);

  test('returns only favorite tracks', () async {
    await repo.upsertTracks([
      copy(1, 10, remoteId: 'a', title: 'Alpha'),
      copy(1, 11, remoteId: 'b', title: 'Beta'),
    ]);
    await repo.setFavorite(Track.makeId(1, 11), true);

    final songs = await repo.tracks(liked);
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

    final songs = await repo.tracks(liked);
    expect(songs.map((t) => t.title), ['Alpha']);
  });

  test('duplicate copies of a liked song collapse to one row', () async {
    await repo.upsertTracks([
      copy(1, 10, date: 1000),
      copy(2, 20, date: 2000),
    ]);
    // Only the second copy is liked; the filter applies before the collapse,
    // so that copy still represents the song.
    await repo.setFavorite(Track.makeId(2, 20), true);

    final songs = await repo.tracks(liked);
    expect(songs, hasLength(1));
    expect(songs.single.id, Track.makeId(2, 20));
  });

  test('orders by title when there is no favorited_at column', () async {
    await repo.upsertTracks([
      copy(1, 10, remoteId: 'a', title: 'Zulu'),
      copy(1, 11, remoteId: 'b', title: 'alpha'),
      copy(1, 12, remoteId: 'c', title: 'Mike'),
    ]);
    for (final id in [10, 11, 12]) {
      await repo.setFavorite(Track.makeId(1, id), true);
    }

    final songs = await repo.tracks(liked);
    expect(songs.map((t) => t.title), ['alpha', 'Mike', 'Zulu']);
  });
}
