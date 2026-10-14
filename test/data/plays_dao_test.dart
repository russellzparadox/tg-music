import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/plays_dao.dart';

final _now = DateTime(2026, 10, 14, 12);

Track _track(
  int messageId, {
  int chatId = 1,
  String title = 'Song',
  String artist = 'Artist',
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
  album: 'Album',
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
  late PlaysDao dao;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = PlaysDao(repo, now: () => _now);
    await repo.addSourceChat(1, 'Chat One');
    await repo.addSourceChat(2, 'Chat Two');
  });

  tearDown(() => repo.close());

  /// Inserts a play [ago] before the fake now without touching counters.
  Future<int> play(
    Track t,
    Duration ago, {
    int listenedMs = 60000,
    bool completed = false,
  }) => repo.database.insert('plays', {
    'track_id': t.id,
    'played_at': _now.subtract(ago).millisecondsSinceEpoch,
    'listened_ms': listenedMs,
    'completed': completed ? 1 : 0,
  });

  test('period boundaries: 8 days ago is in month, not week', () async {
    final a = _track(1);
    await repo.upsertTracks([a]);
    await play(a, const Duration(days: 8));
    await play(a, const Duration(days: 40));
    await play(a, const Duration(days: 400));

    expect((await dao.summary(StatsPeriod.week)).plays, 0);
    expect((await dao.summary(StatsPeriod.month)).plays, 1);
    expect((await dao.summary(StatsPeriod.year)).plays, 2);
    final all = await dao.summary(StatsPeriod.all);
    expect(all.plays, 3);
    expect(all.listenedMs, 180000);
    expect(all.distinctSongs, 1);
    expect(await dao.topSongs(StatsPeriod.week), isEmpty);
    expect((await dao.topSongs(StatsPeriod.month)).single.plays, 1);
  });

  test('duplicate copies of one song count as one song', () async {
    final a = _track(1, remote: 'same');
    final b = _track(2, chatId: 2, remote: 'same');
    await repo.upsertTracks([a, b]);
    await play(a, const Duration(hours: 3));
    await play(b, const Duration(hours: 1)); // latest: representative

    final summary = await dao.summary(StatsPeriod.week);
    expect(summary.plays, 2);
    expect(summary.distinctSongs, 1);
    final top = await dao.topSongs(StatsPeriod.week);
    expect(top, hasLength(1));
    expect(top.single.plays, 2);
    expect(top.single.track.id, b.id);
  });

  test('top songs order: plays, then time listened, then recency', () async {
    final a = _track(1, title: 'A');
    final b = _track(2, title: 'B');
    final c = _track(3, title: 'C');
    final d = _track(4, title: 'D');
    await repo.upsertTracks([a, b, c, d]);
    // A: 2 plays. B and C: 1 play, B listened longer. C and D tie on
    // everything except recency (D more recent). Backfilled rows count.
    await play(a, const Duration(hours: 5), listenedMs: 0);
    await play(a, const Duration(hours: 4), listenedMs: 0);
    await play(b, const Duration(hours: 3), listenedMs: 90000);
    await play(c, const Duration(hours: 2), listenedMs: 30000);
    await play(d, const Duration(hours: 1), listenedMs: 30000);

    final top = await dao.topSongs(StatsPeriod.all);
    expect(top.map((s) => s.track.title), ['A', 'B', 'D', 'C']);
    expect(top.first.listenedMs, 0);
    expect(await dao.topSongs(StatsPeriod.all, limit: 2), hasLength(2));
  });

  test(
    'top artists by time, unknown artist excluded, cover of top song',
    () async {
      final a1 = _track(1, artist: 'Alpha', cover: '/a1.jpg');
      final a2 = _track(2, artist: 'alpha', cover: '/a2.jpg');
      final b = _track(3, artist: 'Beta');
      final u = _track(4, artist: Track.unknownArtist);
      await repo.upsertTracks([a1, a2, b, u]);
      await play(a1, const Duration(hours: 1), listenedMs: 10000);
      await play(a2, const Duration(hours: 1), listenedMs: 10000);
      await play(a2, const Duration(hours: 2), listenedMs: 10000);
      await play(b, const Duration(hours: 1), listenedMs: 100000);
      await play(u, const Duration(hours: 1), listenedMs: 999999);

      final top = await dao.topArtists(StatsPeriod.all);
      expect(top.map((a) => a.artist.toLowerCase()), ['beta', 'alpha']);
      expect(top[1].plays, 3);
      expect(top[1].listenedMs, 30000);
      expect(top[1].coverPath, '/a2.jpg');
      expect(top[0].coverPath, isNull);
    },
  );

  test('top chats skip chats that are no longer sources', () async {
    final a = _track(1, chatId: 1);
    final b = _track(2, chatId: 2);
    final c = _track(3, chatId: 3); // chat 3 is not a source
    await repo.upsertTracks([a, b, c]);
    await play(a, const Duration(hours: 1));
    await play(b, const Duration(hours: 1));
    await play(b, const Duration(hours: 2));
    for (var i = 0; i < 5; i++) {
      await play(c, Duration(hours: i + 1));
    }

    final top = await dao.topChats(StatsPeriod.all);
    expect(top.map((t) => t.title), ['Chat Two', 'Chat One']);
    expect(top.first.plays, 2);
    expect(top.first.chatId, 2);
  });

  test('hidden tracks and removed tracks are excluded everywhere', () async {
    final a = _track(1, artist: 'Alpha');
    final h = _track(2, artist: 'Hidden');
    await repo.upsertTracks([a, h]);
    await play(a, const Duration(hours: 1));
    await play(h, const Duration(hours: 1));
    await repo.database.insert('plays', {
      'track_id': 'gone_1',
      'played_at': _now.millisecondsSinceEpoch,
      'listened_ms': 1,
      'completed': 0,
    });
    await repo.database.rawUpdate(
      'UPDATE tracks SET hidden_at = 1 WHERE id = ?',
      [h.id],
    );

    expect((await dao.summary(StatsPeriod.all)).plays, 1);
    expect((await dao.topSongs(StatsPeriod.all)).single.track.id, a.id);
    expect((await dao.topArtists(StatsPeriod.all)).single.artist, 'Alpha');
    expect((await dao.topChats(StatsPeriod.all)).single.plays, 1);
    expect((await dao.history()).single.track.id, a.id);
  });

  test('history pages newest first with beforePlayId', () async {
    final a = _track(1);
    await repo.upsertTracks([a]);
    final ids = <int>[];
    for (var i = 0; i < 5; i++) {
      ids.add(await play(a, Duration(minutes: 10 - i), completed: i.isEven));
    }

    final first = await dao.history(limit: 2);
    expect(first.map((e) => e.playId), [ids[4], ids[3]]);
    expect(first.first.completed, isTrue);
    expect(first.first.listenedMs, 60000);
    expect(first.first.playedAt, _now.subtract(const Duration(minutes: 6)));
    final next = await dao.history(limit: 2, beforePlayId: first.last.playId);
    expect(next.map((e) => e.playId), [ids[2], ids[1]]);
    final last = await dao.history(limit: 2, beforePlayId: next.last.playId);
    expect(last.map((e) => e.playId), [ids[0]]);
  });

  test('deletePlay decrements play_count and fixes last_played', () async {
    final a = _track(1);
    await repo.upsertTracks([a]);
    final t1 = _now.subtract(const Duration(hours: 2));
    final t2 = _now.subtract(const Duration(hours: 1));
    final id1 = await repo.recordPlay(
      PlayEvent(
        trackId: a.id,
        playedAt: t1,
        listenedMs: 40000,
        completed: false,
      ),
    );
    final id2 = await repo.recordPlay(
      PlayEvent(
        trackId: a.id,
        playedAt: t2,
        listenedMs: 40000,
        completed: true,
      ),
    );
    var versionBumps = 0;
    final sub = repo.changes.listen((_) => versionBumps++);

    await dao.deletePlay(id2);
    var row = (await repo.trackById(a.id))!;
    expect(row.playCount, 1);
    expect(row.lastPlayed, t1);

    // Counter already at 0 stays at 0.
    await repo.database.rawUpdate('UPDATE tracks SET play_count = 0');
    await dao.deletePlay(id1);
    row = (await repo.trackById(a.id))!;
    expect(row.playCount, 0);
    expect(row.lastPlayed, isNull);
    expect(await dao.history(), isEmpty);

    await Future<void>.delayed(Duration.zero);
    expect(versionBumps, greaterThanOrEqualTo(2));
    await sub.cancel();
  });

  test('clearHistory resets plays and counters', () async {
    final a = _track(1);
    await repo.upsertTracks([a]);
    await repo.recordPlay(
      PlayEvent(
        trackId: a.id,
        playedAt: _now,
        listenedMs: 40000,
        completed: false,
      ),
    );
    await dao.clearHistory();
    final row = (await repo.trackById(a.id))!;
    expect(row.playCount, 0);
    expect(row.lastPlayed, isNull);
    expect((await dao.summary(StatsPeriod.all)).plays, 0);
    expect(await dao.history(), isEmpty);
  });
}
