import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/home_dao.dart';
import 'package:tg_music/data/library_repository.dart';

final _now = DateTime(2026, 10, 14, 12);

Track _track(
  int messageId, {
  int chatId = 1,
  String? remoteUniqueId,
  int? addedSec,
}) => Track(
  id: Track.makeId(chatId, messageId),
  chatId: chatId,
  messageId: messageId,
  fileId: messageId * 10,
  remoteUniqueId: remoteUniqueId ?? 'ru_${chatId}_$messageId',
  title: 'Song $messageId',
  artist: 'Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$messageId.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(
    1000 * (addedSec ?? messageId),
  ),
);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LibraryRepository repo;
  late HomeDao dao;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = HomeDao(repo, now: () => _now);
  });
  tearDown(() => repo.close());

  Future<void> play(Track t, Duration ago, {int listenedMs = 60000}) =>
      repo.recordPlay(
        PlayEvent(
          trackId: t.id,
          playedAt: _now.subtract(ago),
          listenedMs: listenedMs,
          completed: true,
        ),
      );

  List<String> ids(List<Track> l) => [for (final t in l) t.id];

  test('recently played: newest first, duplicate copies collapse', () async {
    final a = _track(1);
    final b = _track(2);
    final aCopy = _track(3, chatId: 2, remoteUniqueId: 'ru_1_1');
    await repo.upsertTracks([a, b, aCopy]);
    await play(a, const Duration(hours: 5));
    await play(b, const Duration(hours: 3));
    await play(aCopy, const Duration(hours: 1));

    final list = await dao.recentlyPlayed();
    // One row per song; the copy shown is the one played most recently.
    expect(ids(list), [aCopy.id, b.id]);
  });

  test('recently played skips hidden tracks', () async {
    final a = _track(1);
    final b = _track(2);
    await repo.upsertTracks([a, b]);
    await play(a, const Duration(hours: 2));
    await play(b, const Duration(hours: 1));
    await repo.database.update(
      'tracks',
      {'hidden_at': 1},
      where: 'id = ?',
      whereArgs: [b.id],
    );

    expect(ids(await dao.recentlyPlayed()), [a.id]);
    expect(ids(await dao.mostPlayed()), [a.id]);
    expect(ids(await dao.quickPicks()), [a.id]);
    expect(ids(await dao.recentlyAdded()), [a.id]);
  });

  test('most played counts only plays inside the window', () async {
    final a = _track(1);
    final b = _track(2);
    await repo.upsertTracks([a, b]);
    // a: 3 plays long ago, 1 recent. b: 2 recent.
    for (var i = 0; i < 3; i++) {
      await play(a, Duration(days: 60 + i));
    }
    await play(a, const Duration(days: 1));
    await play(b, const Duration(days: 2));
    await play(b, const Duration(days: 3));

    expect(ids(await dao.mostPlayed()), [b.id, a.id]);
    expect(ids(await dao.mostPlayed(window: const Duration(days: 365))), [
      a.id,
      b.id,
    ]);
    // Only a's play from yesterday falls inside 36 hours.
    expect(ids(await dao.mostPlayed(window: const Duration(hours: 36))), [
      a.id,
    ]);
  });

  test('forgotten favorites: quiet songs only, favorites first', () async {
    final old = _track(1); // played 40 days ago only
    final back = _track(2); // played 40 days ago and yesterday
    final never = _track(3); // never played
    final fav = _track(4); // favorite, played 50 days ago, short listen
    await repo.upsertTracks([old, back, never, fav]);
    await repo.setFavorite(fav.id, true);
    await play(old, const Duration(days: 40), listenedMs: 900000);
    await play(back, const Duration(days: 40));
    await play(back, const Duration(days: 1));
    await play(fav, const Duration(days: 50), listenedMs: 1000);

    final list = await dao.forgottenFavorites();
    expect(ids(list), [fav.id, old.id]);
  });

  test('forgotten favorites ranks by listening time after favorites', () async {
    final a = _track(1);
    final b = _track(2);
    await repo.upsertTracks([a, b]);
    await play(a, const Duration(days: 45), listenedMs: 1000);
    await play(b, const Duration(days: 45), listenedMs: 5000);
    expect(ids(await dao.forgottenFavorites()), [b.id, a.id]);
    // A song played 31 days ago and not since shows up.
    final c = _track(3);
    await repo.upsertTracks([c]);
    await play(c, const Duration(days: 31), listenedMs: 9000);
    expect(ids(await dao.forgottenFavorites()).first, c.id);
  });

  test('quick picks scoring', () async {
    // a: recent + most played 7d + overall => 3 lists.
    // b: favorite, played 20 days ago many times => recent + overall + 0.5.
    // c: played once yesterday => recent + 7d + overall => 3 lists.
    final a = _track(1);
    final b = _track(2);
    final c = _track(3);
    await repo.upsertTracks([a, b, c]);
    await repo.setFavorite(b.id, true);
    for (var i = 0; i < 5; i++) {
      await play(b, Duration(days: 20 + i));
    }
    await play(a, const Duration(hours: 2));
    await play(a, const Duration(hours: 3));
    await play(c, const Duration(hours: 1));

    final list = await dao.quickPicks();
    // Scores: a 3, c 3, b 2.5. Ties by last play: c (1h) before a (2h).
    expect(ids(list), [c.id, a.id, b.id]);
    expect(ids(await dao.quickPicks(limit: 1)), [c.id]);
  });

  test('quick picks is empty without plays (no filler)', () async {
    await repo.upsertTracks([_track(1), _track(2)]);
    expect(await dao.quickPicks(), isEmpty);
    expect(await dao.recentlyPlayed(), isEmpty);
    expect(await dao.forgottenFavorites(), isEmpty);
  });

  test(
    'recently added: newest first, collapsed to the earliest copy',
    () async {
      final a = _track(1, addedSec: 100);
      final b = _track(2, addedSec: 300);
      final aRepost = _track(
        3,
        chatId: 2,
        remoteUniqueId: 'ru_1_1',
        addedSec: 500,
      );
      await repo.upsertTracks([a, b, aRepost]);
      expect(ids(await dao.recentlyAdded()), [b.id, a.id]);
    },
  );

  test('limits are honoured', () async {
    final tracks = [for (var i = 1; i <= 30; i++) _track(i)];
    await repo.upsertTracks(tracks);
    for (final t in tracks) {
      await play(t, Duration(days: 40 + t.messageId));
    }
    expect(await dao.recentlyAdded(), hasLength(20));
    expect(await dao.recentlyAdded(limit: 5), hasLength(5));
    expect(await dao.recentlyPlayed(limit: 7), hasLength(7));
    expect(
      await dao.mostPlayed(limit: 3, window: const Duration(days: 999)),
      hasLength(3),
    );
    expect(await dao.forgottenFavorites(limit: 4), hasLength(4));
    // Union of three lists of 10 can exceed the limit only up to the limit.
    expect(await dao.quickPicks(limit: 5), hasLength(5));
    expect((await dao.quickPicks()).length, lessThanOrEqualTo(20));
  });
}
