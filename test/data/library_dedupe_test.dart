import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';

/// A copy of one audio file. Copies with the same [remoteId] are the same
/// Telegram file (forwarded or re-posted); pass remoteId: '' to test the
/// metadata fallback.
Track copy(
  int chatId,
  int messageId, {
  String remoteId = 'ru_song',
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  String genre = 'Rock',
  int fileSize = 1000,
  Duration duration = const Duration(minutes: 3),
  String? localPath,
  int date = 1000,
}) =>
    Track(
      id: Track.makeId(chatId, messageId),
      chatId: chatId,
      messageId: messageId,
      fileId: messageId * 10,
      remoteUniqueId: remoteId,
      title: title,
      artist: artist,
      album: album,
      genre: genre,
      duration: duration,
      fileSize: fileSize,
      mimeType: 'audio/mpeg',
      fileName: '$title.mp3',
      localPath: localPath,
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

  group('songs list', () {
    test('same remote unique id in two chats shows one row', () async {
      await repo.upsertTracks([
        copy(1, 10, date: 1000),
        copy(2, 20, date: 2000),
        copy(3, 30, remoteId: 'other'),
      ]);
      final songs = await repo.tracks(const LibraryQuery());
      expect(songs, hasLength(2));
      // Earliest added copy represents the song when none is downloaded.
      expect(songs.where((t) => t.remoteUniqueId == 'ru_song').single.id,
          Track.makeId(1, 10));
    });

    test('a downloaded copy is preferred over an earlier, undownloaded one',
        () async {
      await repo.upsertTracks([
        copy(1, 10, date: 1000),
        copy(2, 20, date: 2000, localPath: '/music/song.mp3'),
      ]);
      final songs = await repo.tracks(const LibraryQuery());
      expect(songs, hasLength(1));
      expect(songs.single.id, Track.makeId(2, 20));
      expect(songs.single.isDownloaded, isTrue);
    });

    test('rows are kept in the database', () async {
      await repo.upsertTracks([copy(1, 10), copy(2, 20)]);
      final rows = await repo.database.rawQuery('SELECT COUNT(*) AS n FROM tracks');
      expect(rows.single['n'], 2);
      expect(await repo.trackById(Track.makeId(2, 20)), isNotNull);
    });

    test('search returns one row per song', () async {
      await repo.upsertTracks([
        copy(1, 10, title: 'Blue Monday'),
        copy(2, 20, title: 'Blue Monday'),
      ]);
      final hits =
          await repo.tracks(const LibraryQuery(search: 'monday'));
      expect(hits, hasLength(1));
    });

    test('filtering by chat still shows that chat\'s copy', () async {
      await repo.upsertTracks([copy(1, 10), copy(2, 20)]);
      final inChat2 = await repo.tracks(const LibraryQuery(chatId: 2));
      expect(inChat2.single.id, Track.makeId(2, 20));
    });

    test('downloadedOnly keeps the downloaded copy when others are not',
        () async {
      await repo.upsertTracks([
        copy(1, 10, date: 1000),
        copy(2, 20, date: 2000, localPath: '/music/song.mp3'),
      ]);
      final downloaded =
          await repo.tracks(const LibraryQuery(downloadedOnly: true));
      expect(downloaded.single.id, Track.makeId(2, 20));
    });

    test('metadata fallback collapses rows without a remote id', () async {
      await repo.upsertTracks([
        copy(1, 10, remoteId: '', title: 'Same', artist: 'Band'),
        copy(2, 20, remoteId: '', title: 'SAME', artist: 'band'),
        // Same title and artist but a different file size: a different song.
        copy(3, 30, remoteId: '', title: 'Same', artist: 'Band', fileSize: 5),
      ]);
      final songs = await repo.tracks(const LibraryQuery());
      expect(songs, hasLength(2));
    });
  });

  group('groups', () {
    test('artist, album and genre counts ignore duplicate copies', () async {
      await repo.upsertTracks([
        copy(1, 10, album: 'LP'),
        copy(2, 20, album: 'LP'),
        copy(3, 30, remoteId: 'other', album: 'LP'),
      ]);

      final artists = await repo.groups(GroupField.artist);
      expect(artists.single.trackCount, 2);
      expect(artists.single.totalDuration, const Duration(minutes: 6));

      final albums = await repo.groups(GroupField.album);
      expect(albums.single.trackCount, 2);
      expect(albums.single.subtitle, 'Artist');

      final genres = await repo.groups(GroupField.genre);
      expect(genres.single.trackCount, 2);
    });

    test('group count matches the songs listed for that group', () async {
      await repo.upsertTracks([
        copy(1, 10, artist: 'A'),
        copy(2, 20, artist: 'A'),
        copy(1, 11, remoteId: 'x', artist: 'A'),
        copy(2, 21, remoteId: 'x', artist: 'A'),
      ]);
      final group = (await repo.groups(GroupField.artist)).single;
      final listed = await repo.tracks(LibraryQuery(artist: group.label));
      expect(group.trackCount, listed.length);
    });

    test('search filters group labels after collapsing', () async {
      await repo.upsertTracks([
        copy(1, 10, artist: 'Alpha'),
        copy(2, 20, artist: 'Alpha'),
        copy(1, 11, remoteId: 'x', artist: 'Beta'),
      ]);
      final found = await repo.groups(GroupField.artist, search: 'alp');
      expect(found.map((g) => g.label), ['Alpha']);
      expect(found.single.trackCount, 1);
    });

    test('year and chat groups still count raw rows', () async {
      await repo.upsertTracks([
        copy(1, 10),
        copy(2, 20),
      ]);
      final chats = await repo.groups(GroupField.chat);
      expect(chats.map((g) => g.trackCount), [1, 1]);
    });
  });

  test('playlists keep both copies', () async {
    await repo.upsertTracks([copy(1, 10), copy(2, 20)]);
    final dao = PlaylistDao(repo);
    final playlist = await dao.create('Mix');
    await dao.addTracks(playlist.id, [Track.makeId(1, 10), Track.makeId(2, 20)]);

    final contents = await dao.tracks(playlist.id);
    expect(contents.map((t) => t.id),
        [Track.makeId(1, 10), Track.makeId(2, 20)]);
  });
}
