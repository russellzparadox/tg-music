import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/recap_dao.dart';

final _now = DateTime(2026, 10, 14, 12);

Track _track(
  int messageId, {
  int chatId = 1,
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  String genre = 'Pop',
  String? remote,
  String? cover,
}) => Track(
  id: Track.makeId(chatId, messageId),
  chatId: chatId,
  messageId: messageId,
  fileId: messageId * 10,
  remoteUniqueId: remote ?? 'ru_${chatId}_$messageId',
  title: title,
  artist: artist,
  album: album,
  genre: genre,
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  coverPath: cover,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late RecapDao dao;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = RecapDao(repo, now: () => _now);
  });

  tearDown(() => repo.close());

  const year2026 = RecapPeriod.year(2026);
  const year2025 = RecapPeriod.year(2025);
  const last30 = RecapPeriod.last30Days();

  /// Inserts one play at local time [at] without touching track counters.
  Future<int> play(
    Track t,
    DateTime at, {
    int listenedMs = 60000,
    bool completed = false,
  }) => repo.database.insert('plays', {
    'track_id': t.id,
    'played_at': at.millisecondsSinceEpoch,
    'listened_ms': listenedMs,
    'completed': completed ? 1 : 0,
  });

  Future<void> hide(Track t) => repo.database.update(
    'tracks',
    {'hidden_at': _now.millisecondsSinceEpoch},
    where: 'id = ?',
    whereArgs: [t.id],
  );

  group('empty library', () {
    test('every number is zero and the optional parts are null', () async {
      final r = await dao.recap(year2026);
      expect(r.isEmpty, isTrue);
      expect(r.plays, 0);
      expect(r.listenedMs, 0);
      expect(r.distinctSongs, 0);
      expect(r.activeDays, 0);
      expect(r.longestStreakDays, 0);
      expect(r.topSongs, isEmpty);
      expect(r.topArtists, isEmpty);
      expect(r.topAlbums, isEmpty);
      expect(r.topGenres, isEmpty);
      expect(r.topMonth, isNull);
      expect(r.firstPlay, isNull);
      expect(r.newArtists, 0);
      expect(await dao.availableYears(), isEmpty);
    });
  });

  group('period bounds', () {
    test('a year takes local Jan 1 to Dec 31, nothing outside it', () async {
      final a = _track(1);
      await repo.upsertTracks([a]);
      await play(a, DateTime(2025, 12, 31, 23, 59));
      await play(a, DateTime(2026, 1, 1));
      await play(a, DateTime(2026, 12, 31, 23, 59));
      await play(a, DateTime(2027, 1, 1));

      expect((await dao.recap(year2026)).plays, 2);
      expect((await dao.recap(year2025)).plays, 1);
    });

    test('last 30 days is today plus the 29 days before it', () async {
      final a = _track(1);
      await repo.upsertTracks([a]);
      await play(a, DateTime(2026, 9, 14, 23, 59)); // 31st day back: out
      await play(a, DateTime(2026, 9, 15)); // 30th day back: in
      await play(a, DateTime(2026, 10, 14, 23)); // today: in
      await play(a, DateTime(2026, 10, 15)); // tomorrow: out

      final r = await dao.recap(last30);
      expect(r.period.isLast30Days, isTrue);
      expect(r.plays, 2);
      expect(r.activeDays, 2);
    });

    test('totals and listened minutes', () async {
      final a = _track(1);
      final b = _track(2);
      await repo.upsertTracks([a, b]);
      await play(a, DateTime(2026, 3, 1), listenedMs: 90000);
      await play(b, DateTime(2026, 3, 2), listenedMs: 60000);
      await play(b, DateTime(2026, 3, 3), listenedMs: 30000);

      final r = await dao.recap(year2026);
      expect(r.plays, 3);
      expect(r.listenedMs, 180000);
      expect(r.listenedMinutes, 3);
      expect(r.distinctSongs, 2);
      expect(r.isEmpty, isFalse);
    });
  });

  group('hidden and removed tracks', () {
    test('plays of recycled or removed tracks are not counted', () async {
      final kept = _track(1, title: 'Kept', artist: 'A');
      final recycled = _track(2, title: 'Recycled', artist: 'B');
      final removed = _track(3, title: 'Removed', artist: 'C');
      await repo.upsertTracks([kept, recycled, removed]);
      await play(kept, DateTime(2026, 2, 1));
      await play(recycled, DateTime(2026, 2, 2));
      await play(removed, DateTime(2026, 2, 3));
      await hide(recycled);
      await repo.database.delete(
        'tracks',
        where: 'id = ?',
        whereArgs: [removed.id],
      );

      final r = await dao.recap(year2026);
      expect(r.plays, 1);
      expect(r.distinctSongs, 1);
      expect(r.topSongs.map((s) => s.track.title), ['Kept']);
      expect(r.topArtists.map((g) => g.name), ['A']);
      expect(r.firstPlay!.track.title, 'Kept');
      expect(r.newArtists, 1);
      expect(await dao.availableYears(), [2026]);
    });
  });

  group('top songs', () {
    test('ranked by plays; top five only', () async {
      final tracks = [for (var i = 1; i <= 6; i++) _track(i, title: 'S$i')];
      await repo.upsertTracks(tracks);
      // S1: 3 plays, S2: 2, S3..S6: 1 each.
      for (var i = 0; i < 3; i++) {
        await play(tracks[0], DateTime(2026, 4, 1 + i));
      }
      await play(tracks[1], DateTime(2026, 4, 5));
      await play(tracks[1], DateTime(2026, 4, 6));
      for (var i = 2; i < 6; i++) {
        await play(tracks[i], DateTime(2026, 4, 7 + i));
      }

      final r = await dao.recap(year2026);
      expect(r.topSongs.length, 5);
      expect(r.topSongs.map((s) => s.track.title).take(2), ['S1', 'S2']);
      expect(r.topSongs.first.plays, 3);
      expect(r.topSongs.first.listenedMs, 180000);
    });

    test('duplicate copies of one song count as one song', () async {
      final copyA = _track(1, remote: 'same', title: 'Same');
      final copyB = _track(2, chatId: 2, remote: 'same', title: 'Same');
      await repo.upsertTracks([copyA, copyB]);
      await play(copyA, DateTime(2026, 5, 1));
      await play(copyA, DateTime(2026, 5, 2));
      await play(copyB, DateTime(2026, 5, 3));

      final r = await dao.recap(year2026);
      expect(r.distinctSongs, 1);
      expect(r.topSongs.single.plays, 3);
      // The representative copy is the one played last.
      expect(r.topSongs.single.track.id, copyB.id);
    });
  });

  group('top artists, albums and genres', () {
    test('ranked by listened time; case collapses; unknown left out', () async {
      final ali = _track(1, artist: 'Ali', album: 'Alb1', genre: 'Rock');
      final aliLower = _track(2, artist: 'ali', album: 'alb1', genre: 'rock');
      final sara = _track(3, artist: 'Sara', album: 'Alb2', genre: 'Jazz');
      final nobody = _track(
        4,
        artist: Track.unknownArtist,
        album: Track.unknownAlbum,
        genre: Track.unknownGenre,
      );
      await repo.upsertTracks([ali, aliLower, sara, nobody]);
      await play(sara, DateTime(2026, 6, 1), listenedMs: 60000);
      await play(sara, DateTime(2026, 6, 2), listenedMs: 60000);
      await play(ali, DateTime(2026, 6, 3), listenedMs: 240000);
      await play(aliLower, DateTime(2026, 6, 4), listenedMs: 120000);
      await play(nobody, DateTime(2026, 6, 5), listenedMs: 900000);

      final r = await dao.recap(year2026);
      // Ali: 6 min over 2 plays beats Sara's 2 min over 2 plays.
      expect(r.topArtists.map((g) => g.name), ['Ali', 'Sara']);
      expect(r.topArtists.first.plays, 2);
      expect(r.topArtists.first.listenedMs, 360000);
      expect(r.topAlbums.map((g) => g.name), ['Alb1', 'Alb2']);
      expect(r.topAlbums.first.plays, 2);
      expect(r.topGenres.map((g) => g.name), ['Rock', 'Jazz']);
    });

    test('a group takes the first cover among its tracks', () async {
      final bare = _track(1, artist: 'Ali');
      final covered = _track(2, artist: 'Ali', cover: '/covers/ali.jpg');
      await repo.upsertTracks([bare, covered]);
      await play(bare, DateTime(2026, 7, 1));
      await play(covered, DateTime(2026, 7, 2));

      final r = await dao.recap(year2026);
      expect(r.topArtists.single.coverPath, '/covers/ali.jpg');
    });
  });

  group('listening streak', () {
    test('longest run of consecutive days, across a month end', () async {
      final a = _track(1);
      await repo.upsertTracks([a]);
      // Jan 1-3 (3 days), Jan 5 alone, Jan 30 to Feb 2 (4 days).
      for (final d in [
        DateTime(2026, 1, 1),
        DateTime(2026, 1, 2),
        DateTime(2026, 1, 3),
        DateTime(2026, 1, 5),
        DateTime(2026, 1, 30),
        DateTime(2026, 1, 31),
        DateTime(2026, 2),
        DateTime(2026, 2, 2),
      ]) {
        await play(a, d.add(const Duration(hours: 9)));
      }
      // Several plays in one day still make one day.
      await play(a, DateTime(2026, 1, 2, 20));

      final r = await dao.recap(year2026);
      expect(r.activeDays, 8);
      expect(r.longestStreakDays, 4);
    });

    test('a streak is cut at the period edge', () async {
      final a = _track(1);
      await repo.upsertTracks([a]);
      await play(a, DateTime(2025, 12, 31, 10));
      await play(a, DateTime(2026, 1, 1, 10));

      expect((await dao.recap(year2026)).longestStreakDays, 1);
      expect((await dao.recap(year2025)).longestStreakDays, 1);
    });
  });

  group('most played month', () {
    test('the month with the most plays', () async {
      final a = _track(1);
      await repo.upsertTracks([a]);
      for (var d = 1; d <= 3; d++) {
        await play(a, DateTime(2026, 3, d));
      }
      await play(a, DateTime(2026, 7, 1), listenedMs: 500000);
      await play(a, DateTime(2026, 7, 2), listenedMs: 500000);

      final m = (await dao.recap(year2026)).topMonth!;
      expect(m.month, 3);
      expect(m.plays, 3);
      expect(m.listenedMs, 180000);
    });

    test('a tie goes to the earlier month', () async {
      final a = _track(1);
      await repo.upsertTracks([a]);
      await play(a, DateTime(2026, 7, 1));
      await play(a, DateTime(2026, 7, 2));
      await play(a, DateTime(2026, 3, 1));
      await play(a, DateTime(2026, 3, 2));

      expect((await dao.recap(year2026)).topMonth!.month, 3);
    });
  });

  group('first play', () {
    test('the earliest play in the period, with its track', () async {
      final a = _track(1, title: 'Early');
      final b = _track(2, title: 'Late');
      await repo.upsertTracks([a, b]);
      await play(b, DateTime(2026, 2, 1, 10));
      final earliest = DateTime(2026, 1, 5, 9);
      await play(a, earliest, listenedMs: 42000, completed: true);
      await play(a, DateTime(2025, 6, 1)); // before the year: ignored

      final first = (await dao.recap(year2026)).firstPlay!;
      expect(first.track.title, 'Early');
      expect(first.playedAt, earliest);
      expect(first.listenedMs, 42000);
      expect(first.completed, isTrue);
    });
  });

  group('new artists', () {
    test('artists whose first ever play is in the period', () async {
      final old = _track(1, artist: 'Old');
      final ancient = _track(2, artist: 'Ancient');
      final new1 = _track(3, artist: 'New1');
      final new2 = _track(4, artist: 'New2');
      final nobody = _track(5, artist: Track.unknownArtist);
      await repo.upsertTracks([old, ancient, new1, new2, nobody]);
      await play(old, DateTime(2025, 3, 1));
      await play(old, DateTime(2026, 3, 1));
      await play(ancient, DateTime(2025, 3, 2));
      await play(new1, DateTime(2026, 4, 1));
      await play(new1, DateTime(2026, 4, 2));
      await play(new2, DateTime(2026, 5, 1));
      await play(nobody, DateTime(2026, 5, 2));

      expect((await dao.recap(year2026)).newArtists, 2);
      expect((await dao.recap(year2025)).newArtists, 2);
    });
  });

  group('available years', () {
    test('years with visible plays, newest first', () async {
      final a = _track(1);
      final gone = _track(2);
      await repo.upsertTracks([a, gone]);
      await play(a, DateTime(2024, 6, 1));
      await play(a, DateTime(2026, 6, 1));
      await play(a, DateTime(2026, 7, 1));
      await play(gone, DateTime(2023, 6, 1));
      await hide(gone);

      expect(await dao.availableYears(), [2026, 2024]);
    });
  });

  group('RecapPeriod', () {
    test('equality by value; last 30 days differs from any year', () {
      expect(const RecapPeriod.year(2026), const RecapPeriod.year(2026));
      expect(const RecapPeriod.year(2026), isNot(const RecapPeriod.year(2025)));
      expect(const RecapPeriod.last30Days(), const RecapPeriod.last30Days());
      expect(
        const RecapPeriod.last30Days(),
        isNot(const RecapPeriod.year(2026)),
      );
      expect(const RecapPeriod.year(2026).isLast30Days, isFalse);
    });

    test('range: a year is local Jan 1 up to next Jan 1', () {
      final (start, end) = dao.range(const RecapPeriod.year(2026));
      expect(start, DateTime(2026).millisecondsSinceEpoch);
      expect(end, DateTime(2027).millisecondsSinceEpoch);
    });
  });
}
