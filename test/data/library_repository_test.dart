import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track makeTrack(
  int messageId, {
  int chatId = 1,
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  String genre = 'Rock',
  int? year,
  int? trackNumber,
  Duration duration = const Duration(minutes: 3),
  String? localPath,
}) =>
    Track(
      id: Track.makeId(chatId, messageId),
      chatId: chatId,
      messageId: messageId,
      fileId: messageId * 10,
      remoteUniqueId: 'ru_${chatId}_$messageId',
      title: title,
      artist: artist,
      album: album,
      genre: genre,
      year: year,
      trackNumber: trackNumber,
      duration: duration,
      fileSize: 1000,
      mimeType: 'audio/mpeg',
      fileName: '$title.mp3',
      localPath: localPath,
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

  test('upsert inserts new rows and preserves local state on re-sync',
      () async {
    final t = makeTrack(1, title: 'Old', artist: 'A1', localPath: '/x.mp3');
    expect(await repo.upsertTracks([t, makeTrack(2)]), 2);

    await repo.markPlayed(t.id);
    await repo.setFavorite(t.id, true);
    await repo.updateTrack(
        (await repo.trackById(t.id))!.copyWith(coverPath: '/c.jpg'));

    // Re-sync with changed Telegram metadata, same id.
    final resynced = makeTrack(1, title: 'New', artist: 'A2');
    expect(await repo.upsertTracks([resynced]), 0);

    final row = (await repo.trackById(t.id))!;
    expect(row.title, 'New'); // not tag-read yet, so Telegram data wins
    expect(row.artist, 'A2');
    expect(row.localPath, '/x.mp3');
    expect(row.coverPath, '/c.jpg');
    expect(row.playCount, 1);
    expect(row.lastPlayed, isNotNull);
    expect(row.favorite, isTrue);
  });

  test('upsert keeps tag-derived fields once tags_read is set', () async {
    final t = makeTrack(1, title: 'Tagged', album: 'TagAlbum', year: 1999);
    await repo.upsertTracks([t]);
    await repo.updateTrack(t.copyWith(tagsRead: true));

    await repo.upsertTracks([makeTrack(1, title: 'Telegram', album: '')]);
    final row = (await repo.trackById(t.id))!;
    expect(row.title, 'Tagged');
    expect(row.album, 'TagAlbum');
    expect(row.year, 1999);
    expect(row.tagsRead, isTrue);
  });

  test('tracks sort by artist desc case-insensitively with year nulls last',
      () async {
    await repo.upsertTracks([
      makeTrack(1, artist: 'bravo', year: 2001),
      makeTrack(2, artist: 'Alpha', year: 1990),
      makeTrack(3, artist: 'charlie', year: null),
      makeTrack(4, artist: 'Delta', year: 2010),
    ]);

    final byArtistDesc = await repo.tracks(const LibraryQuery(
      sort: TrackSort.artist,
      descending: true,
    ));
    expect(byArtistDesc.map((t) => t.artist).toList(),
        ['Delta', 'charlie', 'bravo', 'Alpha']);

    final byYearDesc = await repo.tracks(const LibraryQuery(
      sort: TrackSort.year,
      descending: true,
    ));
    expect(byYearDesc.map((t) => t.year).toList(), [2010, 2001, 1990, null]);
  });

  test('filters by genre and search text together', () async {
    await repo.upsertTracks([
      makeTrack(1, title: 'Blue Sky', genre: 'Rock'),
      makeTrack(2, title: 'Blue Jazz', genre: 'Jazz'),
      makeTrack(3, title: 'Red Sky', genre: 'Rock', artist: 'Blue Band'),
      makeTrack(4, title: '100% Pure', genre: 'Rock'),
    ]);

    final rockBlue = await repo.tracks(const LibraryQuery(
      genre: 'Rock',
      search: 'blue',
    ));
    expect(rockBlue.map((t) => t.title).toList(), ['Blue Sky', 'Red Sky']);

    final percent = await repo.tracks(const LibraryQuery(search: '100%'));
    expect(percent.map((t) => t.title).toList(), ['100% Pure']);
  });

  test('groups by artist with counts and durations', () async {
    await repo.upsertTracks([
      makeTrack(1, artist: 'beta', duration: const Duration(seconds: 60)),
      makeTrack(2, artist: 'beta', duration: const Duration(seconds: 90)),
      makeTrack(3, artist: 'Alpha', duration: const Duration(seconds: 30)),
    ]);

    final groups = await repo.groups(GroupField.artist);
    expect(groups.map((g) => g.label).toList(), ['Alpha', 'beta']);
    expect(groups[1].trackCount, 2);
    expect(groups[1].totalDuration, const Duration(seconds: 150));
    expect(groups[0].subtitle, isNull);

    final filtered = await repo.groups(GroupField.artist, search: 'AL');
    expect(filtered.map((g) => g.label).toList(), ['Alpha']);
  });

  test('album groups carry the most common artist as subtitle', () async {
    await repo.upsertTracks([
      makeTrack(1, album: 'LP', artist: 'Band'),
      makeTrack(2, album: 'LP', artist: 'Band'),
      makeTrack(3, album: 'LP', artist: 'Guest'),
      makeTrack(4, album: 'Single', artist: 'Guest'),
    ]);

    final groups = await repo.groups(GroupField.album);
    expect(groups.length, 2);
    expect(groups[0].label, 'LP');
    expect(groups[0].trackCount, 3);
    expect(groups[0].subtitle, 'Band');
    expect(groups[1].subtitle, 'Guest');
  });

  test('genre groups and year groups skip null years', () async {
    await repo.upsertTracks([
      makeTrack(1, genre: 'Pop', year: 2000),
      makeTrack(2, genre: 'pop', year: null),
      makeTrack(3, genre: 'Jazz', year: 2000),
    ]);

    final genres = await repo.groups(GroupField.genre);
    expect(genres.map((g) => g.label).toList(), ['Jazz', 'Pop']);

    final years = await repo.groups(GroupField.year);
    expect(years.length, 1);
    expect(years.single.key, '2000');
    expect(years.single.trackCount, 2);
  });

  test('chat groups use the source chat title as label', () async {
    await repo.addSourceChat(7, 'My Chat');
    await repo.upsertTracks([makeTrack(1, chatId: 7), makeTrack(2, chatId: 7)]);

    final groups = await repo.groups(GroupField.chat);
    expect(groups.single.label, 'My Chat');
    expect(groups.single.key, '7');
    expect(groups.single.trackCount, 2);
  });

  test('removeSourceChat deletes its tracks and leaves others', () async {
    await repo.addSourceChat(1, 'One');
    await repo.addSourceChat(2, 'Two');
    await repo.upsertTracks([
      makeTrack(1, chatId: 1),
      makeTrack(2, chatId: 2),
      makeTrack(3, chatId: 2),
    ]);

    await repo.removeSourceChat(2);

    expect(await repo.tracks(const LibraryQuery()), hasLength(1));
    final chats = await repo.sourceChats();
    expect(chats.map((c) => c.chatId).toList(), [1]);
    expect(chats.single.trackCount, 1);
  });

  test('source chats track last sync and title updates', () async {
    await repo.addSourceChat(5, 'Old title');
    await repo.addSourceChat(5, 'New title');
    final when = DateTime.fromMillisecondsSinceEpoch(123456);
    await repo.setLastSynced(5, when);

    final chat = (await repo.sourceChats()).single;
    expect(chat.title, 'New title');
    expect(chat.lastSynced, when);
  });

  test('tracksNeedingTags returns downloaded but untagged tracks', () async {
    await repo.upsertTracks([
      makeTrack(1, localPath: '/a.mp3'),
      makeTrack(2),
      makeTrack(3, localPath: '/c.mp3'),
    ]);
    await repo.updateTrack(
        (await repo.trackById(Track.makeId(1, 3)))!.copyWith(tagsRead: true));

    final need = await repo.tracksNeedingTags();
    expect(need.map((t) => t.messageId).toList(), [1]);
  });

  test('changes emits after writes', () async {
    final events = <void>[];
    final sub = repo.changes.listen(events.add);
    await repo.upsertTracks([makeTrack(1)]);
    await repo.markPlayed(Track.makeId(1, 1));
    // A like has its own narrow stream (see favorite_changes_test.dart).
    await repo.setFavorite(Track.makeId(1, 1), true);
    await Future<void>.delayed(Duration.zero);
    expect(events.length, 2);
    await sub.cancel();
  });

  test('saveDownloadResult keeps user state and writes tag results', () async {
    final t = makeTrack(1, title: 'Telegram title');
    await repo.upsertTracks([t]);
    await repo.setFavorite(t.id, true);
    await repo.markPlayed(t.id);

    final saved = await repo.saveDownloadResult(
      t.id,
      fileId: 99,
      localPath: '/new.mp3',
      tagsRead: true,
      title: 'Tag title',
    );

    expect(saved, isNotNull);
    expect(saved!.favorite, isTrue);
    expect(saved.playCount, 1);
    expect(saved.lastPlayed, isNotNull);
    expect(saved.title, 'Tag title');
    expect(saved.fileId, 99);
    expect(saved.localPath, '/new.mp3');
    expect(saved.tagsRead, isTrue);
  });

  test('year groups are newest first, compared as numbers', () async {
    await repo.upsertTracks([
      makeTrack(1, year: 1999),
      makeTrack(2, year: 2001),
      makeTrack(3, year: 985),
    ]);

    final years = await repo.groups(GroupField.year);
    expect(years.map((g) => g.label).toList(), ['2001', '1999', '985']);
  });
  test('saveDownloadResult stamps downloadedAt once and never overwrites it',
      () async {
    final t = makeTrack(1);
    await repo.upsertTracks([t]);
    await repo.saveDownloadResult(t.id, fileId: 1, localPath: '/a.mp3');
    final first = (await repo.trackById(t.id))!.downloadedAt;
    expect(first, isNotNull);

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.saveDownloadResult(t.id, fileId: 1, localPath: '/a.mp3');
    expect((await repo.trackById(t.id))!.downloadedAt, first);
  });

  test('upsertTracks keeps downloadedAt for existing rows', () async {
    final t = makeTrack(1);
    await repo.upsertTracks([t]);
    await repo.saveDownloadResult(t.id, fileId: 1, localPath: '/a.mp3');
    final stamped = (await repo.trackById(t.id))!.downloadedAt;

    await repo.upsertTracks([makeTrack(1, title: 'Renamed')]);
    expect((await repo.trackById(t.id))!.downloadedAt, stamped);
  });

  test('downloadedTracksLru puts the least recently used first', () async {
    await repo.upsertTracks([makeTrack(1), makeTrack(2), makeTrack(3)]);
    // Downloaded in order 1, 2, 3 (downloadedAt rises with each call).
    for (final id in ['1_1', '1_2', '1_3']) {
      await Future<void>.delayed(const Duration(milliseconds: 3));
      await repo.saveDownloadResult(id, fileId: 1, localPath: '/$id.mp3');
    }
    // Playing track 1 makes it the most recently used. The delay keeps its
    // stamp from tying with the last download on a fast machine.
    await Future<void>.delayed(const Duration(milliseconds: 3));
    await repo.markPlayed('1_1');

    final lru = await repo.downloadedTracksLru();
    expect(lru.map((t) => t.id).toList(), ['1_2', '1_3', '1_1']);
  });

  test('downloadedBytes and downloadedTracks only count local files', () async {
    await repo.upsertTracks([
      makeTrack(1, chatId: 1),
      makeTrack(2, chatId: 2),
    ]);
    await repo.saveDownloadResult('1_1', fileId: 1, localPath: '/1.mp3');
    await repo.saveDownloadResult('2_2', fileId: 2, localPath: '/2.mp3');

    expect(await repo.downloadedBytes(), 2000);
    expect(await repo.downloadedBytes(chatId: 1), 1000);
    expect((await repo.downloadedTracks(chatId: 2)).map((t) => t.id),
        ['2_2']);
  });

  test('maxMessageId is the newest stored message of the chat, or 0', () async {
    expect(await repo.maxMessageId(1), 0);
    await repo.upsertTracks([makeTrack(5), makeTrack(12), makeTrack(7, chatId: 2)]);
    expect(await repo.maxMessageId(1), 12);
    expect(await repo.maxMessageId(2), 7);
  });

  test('clearLocalPaths drops the local file and notifies', () async {
    final t = makeTrack(1);
    await repo.upsertTracks([t]);
    await repo.saveDownloadResult(t.id, fileId: 1, localPath: '/a.mp3');

    final changed = expectLater(repo.changes, emits(anything));
    await repo.clearLocalPaths([t.id]);
    await changed;

    final row = (await repo.trackById(t.id))!;
    expect(row.localPath, isNull);
    expect(row.downloadedAt, isNull);
  });

  test('removeSourceChat removes lyrics, exports and playlist rows of that chat only',
      () async {
    await repo.upsertTracks([makeTrack(1, chatId: 1), makeTrack(2, chatId: 2)]);
    await repo.addSourceChat(1, 'One');
    await repo.addSourceChat(2, 'Two');
    final db = repo.database;
    for (final id in ['1_1', '2_2']) {
      await db.insert('lyrics', {
        'track_id': id,
        'source': 'none',
        'instrumental': 0,
        'fetched_at': 1,
      });
      await db.insert('track_exports', {
        'track_id': id,
        'uri': 'content://$id',
        'relative_path': 'Music/$id.mp3',
        'exported_at': 1,
      });
    }
    await db.insert('playlists', {'id': 1, 'name': 'P', 'created_at': 1, 'updated_at': 1});
    await db.insert('playlist_tracks', {
      'playlist_id': 1,
      'track_id': '1_1',
      'position': 0,
      'added_at': 1,
    });
    await db.insert('playlist_tracks', {
      'playlist_id': 1,
      'track_id': '2_2',
      'position': 1,
      'added_at': 1,
    });

    await repo.removeSourceChat(1);

    expect(await db.query('lyrics', columns: ['track_id']), [
      {'track_id': '2_2'}
    ]);
    expect(await db.query('track_exports', columns: ['track_id']), [
      {'track_id': '2_2'}
    ]);
    expect(await db.query('playlist_tracks', columns: ['track_id']), [
      {'track_id': '2_2'}
    ]);
  });

  test('clearAll also empties the v2 tables', () async {
    await repo.upsertTracks([makeTrack(1)]);
    final db = repo.database;
    await db.insert('lyrics', {
      'track_id': '1_1',
      'source': 'none',
      'instrumental': 0,
      'fetched_at': 1,
    });
    await db.insert('playlists', {'id': 1, 'name': 'P', 'created_at': 1, 'updated_at': 1});

    await repo.clearAll();

    expect(await db.query('lyrics'), isEmpty);
    expect(await db.query('playlists'), isEmpty);
    expect(await repo.tracks(const LibraryQuery()), isEmpty);
  });
  group('schema v3 additions', () {
    Future<List<String>> titles(TrackSort s, {bool desc = false}) async => [
          for (final t in await repo.tracks(LibraryQuery(sort: s, descending: desc)))
            t.title,
        ];

    test('recordPlay inserts a row, bumps the track and notifies', () async {
      await repo.upsertTracks([makeTrack(1)]);
      var notified = 0;
      final sub = repo.changes.listen((_) => notified++);
      final at = DateTime.fromMillisecondsSinceEpoch(5000);

      final id = await repo.recordPlay(PlayEvent(
          trackId: '1_1', playedAt: at, listenedMs: 31000, completed: false));
      await Future<void>.delayed(Duration.zero);

      final rows = await repo.database.query('plays');
      expect(rows.single['id'], id);
      expect(rows.single['listened_ms'], 31000);
      expect(rows.single['completed'], 0);
      final track = (await repo.trackById('1_1'))!;
      expect(track.playCount, 1);
      expect(track.lastPlayed, at);
      expect(notified, greaterThan(0));
      await sub.cancel();
    });

    test('updatePlay changes only that play row and does not notify', () async {
      await repo.upsertTracks([makeTrack(1), makeTrack(2)]);
      final a = await repo.recordPlay(PlayEvent(
          trackId: '1_1', playedAt: DateTime(2026), listenedMs: 1, completed: false));
      await repo.recordPlay(PlayEvent(
          trackId: '1_2', playedAt: DateTime(2026), listenedMs: 2, completed: false));
      var notified = 0;
      final sub = repo.changes.listen((_) => notified++);

      await repo.updatePlay(a, listenedMs: 99000, completed: true);
      await Future<void>.delayed(Duration.zero);

      final rows = await repo.database.query('plays', orderBy: 'id');
      expect(rows[0]['listened_ms'], 99000);
      expect(rows[0]['completed'], 1);
      expect(rows[1]['listened_ms'], 2);
      expect(notified, 0);
      await sub.cancel();
    });

    test('tracksByIds keeps the given order, omits unknown ids, handles >500',
        () async {
      await repo.upsertTracks([for (var i = 1; i <= 3; i++) makeTrack(i)]);
      final got = await repo.tracksByIds(['1_3', 'nope', '1_1']);
      expect(got.map((t) => t.id), ['1_3', '1_1']);

      final many = [for (var i = 1; i <= 1200; i++) makeTrack(1000 + i)];
      await repo.upsertTracks(many);
      final ids = [for (final t in many) t.id];
      final all = await repo.tracksByIds(ids);
      expect(all, hasLength(1200));
      expect(all.first.id, ids.first);
      expect(all.last.id, ids.last);
    });

    test('removeSourceChat removes only that chat plays', () async {
      await repo.addSourceChat(1, 'One');
      await repo.addSourceChat(2, 'Two');
      await repo.upsertTracks([makeTrack(1), makeTrack(2, chatId: 2)]);
      final at = DateTime(2026);
      await repo.recordPlay(PlayEvent(trackId: '1_1', playedAt: at, listenedMs: 1, completed: false));
      await repo.recordPlay(PlayEvent(trackId: '2_2', playedAt: at, listenedMs: 1, completed: false));

      await repo.removeSourceChat(1);

      final plays = await repo.database.query('plays');
      expect(plays.map((r) => r['track_id']), ['2_2']);
    });

    test('clearAll empties plays and search_history', () async {
      await repo.upsertTracks([makeTrack(1)]);
      await repo.recordPlay(PlayEvent(
          trackId: '1_1', playedAt: DateTime(2026), listenedMs: 1, completed: false));
      await repo.database.insert('search_history', {'query': 'x y', 'used_at': 1});

      await repo.clearAll();

      expect(await repo.database.query('plays'), isEmpty);
      expect(await repo.database.query('search_history'), isEmpty);
    });

    test('every sort key works in both directions; unknown year and zero duration sort last',
        () async {
      await repo.upsertTracks([
        makeTrack(1, title: 'C', artist: 'Y', album: 'M', year: 2001,
            duration: const Duration(minutes: 2)),
        makeTrack(2, title: 'a', artist: 'Z', album: 'K', year: null,
            duration: Duration.zero),
        makeTrack(3, title: 'B', artist: 'X', album: 'L', year: 1999,
            duration: const Duration(minutes: 5)),
      ]);
      await repo.markPlayed('1_3');
      await repo.markPlayed('1_3');
      await repo.markPlayed('1_1');

      expect(await titles(TrackSort.title), ['a', 'B', 'C']);
      expect(await titles(TrackSort.title, desc: true), ['C', 'B', 'a']);
      expect(await titles(TrackSort.artist), ['B', 'C', 'a']);
      expect(await titles(TrackSort.artist, desc: true), ['a', 'C', 'B']);
      expect(await titles(TrackSort.album), ['a', 'B', 'C']);
      expect(await titles(TrackSort.album, desc: true), ['C', 'B', 'a']);
      expect(await titles(TrackSort.dateAdded), ['C', 'a', 'B']);
      expect(await titles(TrackSort.dateAdded, desc: true), ['B', 'a', 'C']);
      expect(await titles(TrackSort.playCount), ['a', 'C', 'B']);
      expect(await titles(TrackSort.playCount, desc: true), ['B', 'C', 'a']);
      expect(await titles(TrackSort.duration), ['C', 'B', 'a']);
      expect(await titles(TrackSort.duration, desc: true), ['B', 'C', 'a']);
      expect(await titles(TrackSort.year), ['B', 'C', 'a']);
      expect(await titles(TrackSort.year, desc: true), ['C', 'B', 'a']);
    });

    test('hidden tracks leave lists, groups, counts and tracksByIds', () async {
      await repo.addSourceChat(1, 'Chat');
      await repo.upsertTracks([
        makeTrack(1),
        makeTrack(2, artist: 'Other'),
      ]);
      await repo.database.update('tracks', {'hidden_at': 5},
          where: 'id = ?', whereArgs: ['1_2']);

      expect((await repo.tracks(const LibraryQuery())).map((t) => t.id), ['1_1']);
      expect((await repo.groups(GroupField.artist)).map((g) => g.label),
          ['Artist']);
      expect((await repo.groups(GroupField.chat)).single.trackCount, 1);
      expect((await repo.sourceChats()).single.trackCount, 1);
      expect((await repo.tracksByIds(['1_1', '1_2'])).map((t) => t.id), ['1_1']);
    });

    test('a re-sync keeps hidden_at on existing rows', () async {
      await repo.upsertTracks([makeTrack(1)]);
      await repo.database.update('tracks', {'hidden_at': 7},
          where: 'id = ?', whereArgs: ['1_1']);

      await repo.upsertTracks([makeTrack(1, title: 'Renamed')]);

      final row = (await repo.database.query('tracks', where: 'id = ?', whereArgs: ['1_1'])).single;
      expect(row['hidden_at'], 7);
      expect(row['title'], 'Renamed');
    });
  });
}
