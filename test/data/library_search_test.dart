import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/library_search.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';

Track _song(
  int messageId, {
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  String genre = 'Rock',
  String fileName = 'file.mp3',
  int chatId = 1,
  String source = Track.sourceTelegram,
}) => Track(
  id: source == Track.sourceYoutube
      ? 'yt:$messageId'
      : Track.makeId(chatId, messageId),
  chatId: chatId,
  messageId: messageId,
  fileId: messageId,
  remoteUniqueId: 'ru_${chatId}_$messageId',
  title: title,
  artist: artist,
  album: album,
  genre: genre,
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: fileName,
  source: source,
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
  tearDown(() => repo.close());

  Set<String> titles(LibrarySearchResults r) => {
    for (final t in r.songs) t.title,
  };

  test('songs match title, artist, album, genre and file name', () async {
    await repo.upsertTracks([
      _song(
        1,
        title: 'Alpha',
        artist: 'Ziggy',
        album: 'Stardust',
        genre: 'Glam',
        fileName: 'alpha_track.mp3',
      ),
    ]);
    for (final q in ['alpha', 'ziggy', 'stardust', 'glam', 'alpha_track']) {
      final r = await repo.search(q);
      expect(titles(r), {'Alpha'}, reason: q);
    }
    expect((await repo.search('nothing here')).isEmpty, isTrue);
  });

  test('every term must match, in any field', () async {
    await repo.upsertTracks([
      _song(1, title: 'Blue Monday', artist: 'New Order'),
      _song(2, title: 'Blue Velvet', artist: 'Bobby Vinton'),
    ]);
    expect(titles(await repo.search('blue order')), {'Blue Monday'});
    expect(titles(await repo.search('  BLUE   velvet ')), {'Blue Velvet'});
  });

  test(
    'Persian and Arabic spellings, ZWNJ and digits match each other',
    () async {
      await repo.upsertTracks([
        _song(1, title: 'می‌خواهم', artist: 'علی', album: 'آلبوم ۱۳۹۹'),
        _song(2, title: 'کتاب', artist: 'محمد', album: 'Other'),
      ]);
      expect(titles(await repo.search('میخواهم')), {'می‌خواهم'});
      expect(titles(await repo.search('می‌خواهم')), {'می‌خواهم'});
      expect(titles(await repo.search('علي')), {'می‌خواهم'});
      expect(titles(await repo.search('آلبوم 1399')), {'می‌خواهم'});
      expect(titles(await repo.search('آلبوم ۱۳۹۹')), {'می‌خواهم'});
      expect(titles(await repo.search('ڪتاب')), isEmpty);
      expect(titles(await repo.search('كتاب')), {'کتاب'});
    },
  );

  test('Latin diacritics and case are ignored', () async {
    await repo.upsertTracks([_song(1, title: 'Déjà Vu', artist: 'Beyoncé')]);
    expect(titles(await repo.search('deja vu')), {'Déjà Vu'});
    expect(titles(await repo.search('BEYONCE')), {'Déjà Vu'});
    expect(titles(await repo.search('beyoncé')), {'Déjà Vu'});
  });

  test(
    'artists, albums and genres come back as groups with song counts',
    () async {
      await repo.upsertTracks([
        _song(
          1,
          title: 'One',
          artist: 'Pink Floyd',
          album: 'Wall',
          genre: 'Prog Rock',
        ),
        _song(
          2,
          title: 'Two',
          artist: 'Pink Floyd',
          album: 'Wall',
          genre: 'Prog Rock',
        ),
        _song(
          3,
          title: 'Three',
          artist: 'Pink Floyd',
          album: 'Animals',
          genre: 'Prog Rock',
        ),
        _song(4, title: 'Four', artist: 'Queen', album: 'Jazz', genre: 'Rock'),
      ]);
      final r = await repo.search('pink');
      expect(r.artists.map((g) => (g.label, g.trackCount)).toList(), [
        ('Pink Floyd', 3),
      ]);
      expect(r.albums, isEmpty);

      final prog = await repo.search('prog');
      expect(prog.genres.map((g) => (g.label, g.trackCount)).toList(), [
        ('Prog Rock', 3),
      ]);

      final wall = await repo.search('wall');
      expect(wall.albums.map((g) => (g.label, g.trackCount)).toList(), [
        ('Wall', 2),
      ]);
      // Songs also match their artist, album or genre.
      expect(titles(await repo.search('wall')), {'One', 'Two'});
    },
  );

  test('artist names match regardless of Persian spelling', () async {
    await repo.upsertTracks([_song(1, title: 'a', artist: 'علی رضایی')]);
    final r = await repo.search('علي رضايي');
    expect(r.artists.map((g) => g.label), ['علی رضایی']);
  });

  test('playlists match by name with their track counts', () async {
    await repo.upsertTracks([_song(1, title: 'a'), _song(2, title: 'b')]);
    final dao = PlaylistDao(repo);
    final p = await dao.create('Road Trip');
    await dao.addTracks(p.id, [Track.makeId(1, 1), Track.makeId(1, 2)]);
    await dao.create('Gym');
    final r = await repo.search('trip');
    expect(r.playlists.map((h) => (h.name, h.trackCount)).toList(), [
      ('Road Trip', 2),
    ]);
    expect((await repo.search('gym')).playlists.single.name, 'Gym');
  });

  test('hidden songs (recycle bin) never match, songs or groups', () async {
    await repo.upsertTracks([
      _song(1, title: 'Keep', artist: 'Shared'),
      _song(2, title: 'Gone', artist: 'Shared'),
    ]);
    await RecycleBinDao(repo).hide([Track.makeId(1, 2)]);
    final r = await repo.search('shared');
    expect(titles(r), {'Keep'});
    expect(r.artists.single.trackCount, 1);
    expect(titles(await repo.search('gone')), isEmpty);
  });

  test('a YouTube song played but not in the library does not match', () async {
    final yt = _song(9, title: 'Hidden Tune', source: Track.sourceYoutube);
    await repo.rememberPlayedYoutube(yt);
    expect(titles(await repo.search('hidden tune')), isEmpty);
    await repo.addYoutubeToLibrary(yt);
    expect(titles(await repo.search('hidden tune')), {'Hidden Tune'});
  });

  test('turned-off sources do not match', () async {
    await repo.upsertTracks([
      _song(1, title: 'Telegram Tune', artist: 'Common'),
      _song(
        2,
        title: 'YouTube Tune',
        artist: 'Common',
        source: Track.sourceYoutube,
      ),
    ]);
    await repo.addYoutubeToLibrary(
      _song(
        2,
        title: 'YouTube Tune',
        artist: 'Common',
        source: Track.sourceYoutube,
      ),
    );
    expect(titles(await repo.search('common')), {
      'Telegram Tune',
      'YouTube Tune',
    });

    repo.setYoutubeVisible(false);
    expect(titles(await repo.search('common')), {'Telegram Tune'});
    expect((await repo.search('common')).artists.single.trackCount, 1);
    repo.setYoutubeVisible(true);

    repo.setTelegramVisible(false);
    expect(titles(await repo.search('common')), {'YouTube Tune'});
    expect((await repo.search('common')).playlists, isEmpty);
    repo.setTelegramVisible(true);
  });

  test(
    'sections and limit: only asked sections, songTotal counts all',
    () async {
      await repo.upsertTracks([
        for (var i = 1; i <= 8; i++)
          _song(i, title: 'Jam $i', artist: 'Band $i'),
      ]);
      final top = await repo.search('jam', limit: 5);
      expect(top.songs, hasLength(5));
      expect(top.songTotal, 8);
      expect(top.artists, isEmpty);
      // Groups are not capped by limit; only songs are.
      final bands = await repo.search('band', limit: 5);
      expect(bands.artists, hasLength(8));
      expect(bands.songs, hasLength(5));
      expect(bands.songTotal, 8);

      final songsOnly = await repo.search(
        'jam',
        sections: {LibrarySection.songs},
      );
      expect(songsOnly.songs, hasLength(8));
      expect(songsOnly.artists, isEmpty);
      expect(songsOnly.playlists, isEmpty);
    },
  );

  test(
    'the search key follows edits made through SQL and updateTrack',
    () async {
      await repo.upsertTracks([_song(1, title: 'Edit me', artist: 'Before')]);
      expect(titles(await repo.search('before')), {'Edit me'});

      await repo.saveMetaEdit(
        Track.makeId(1, 1),
        title: 'Edit me',
        artist: 'After',
        album: 'Album',
        genre: 'Rock',
      );
      expect(titles(await repo.search('before')), isEmpty);
      expect(titles(await repo.search('after')), {'Edit me'});
    },
  );

  test('empty or blank queries return nothing', () async {
    await repo.upsertTracks([_song(1)]);
    expect((await repo.search('')).isEmpty, isTrue);
    expect((await repo.search('   ')).isEmpty, isTrue);
  });

  test('the songs tab search uses the same normalised matching', () async {
    await repo.upsertTracks([_song(1, title: 'می‌خواهم', artist: 'Someone')]);
    final rows = await repo.tracks(const LibraryQuery(search: 'میخواهم'));
    expect(rows.map((t) => t.title), ['می‌خواهم']);
  });
}
