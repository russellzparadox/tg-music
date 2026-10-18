import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/queue_persistence.dart';
import 'package:tg_music/player/queue_store.dart';

Track _track(int n) => Track(
  id: Track.makeId(1, n),
  chatId: 1,
  messageId: n,
  fileId: n * 10,
  remoteUniqueId: 'ru_$n',
  title: 'Song $n',
  artist: 'Artist',
  album: 'Album',
  genre: 'Rock',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$n.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
);

String _id(int n) => Track.makeId(1, n);

class _RestoreCall {
  _RestoreCall(
    this.tracks,
    this.index,
    this.position,
    this.shuffle,
    this.repeat, [
    this.order,
    this.nextUp = const [],
    this.anchor,
  ]);
  final List<int>? order;
  final List<int> nextUp;
  final int? anchor;
  final List<Track> tracks;
  final int index;
  final Duration position;
  final bool shuffle;
  final RepeatMode repeat;
}

/// Exposes a driven snapshot stream and records restoreQueue calls.
class _FakePlayer extends Fake implements PlayerService {
  _FakePlayer({PlayerSnapshot initial = const PlayerSnapshot()})
    : _snapshot = initial;

  PlayerSnapshot _snapshot;
  final _controller = StreamController<PlayerSnapshot>.broadcast();
  final restores = <_RestoreCall>[];

  void emit(PlayerSnapshot s) {
    _snapshot = s;
    _controller.add(s);
  }

  @override
  PlayerSnapshot get snapshot => _snapshot;

  @override
  Stream<PlayerSnapshot> get snapshots => Stream.multi((c) {
    c.add(_snapshot);
    final sub = _controller.stream.listen(c.add);
    c.onCancel = sub.cancel;
  });

  @override
  Future<void> restoreQueue(
    List<Track> tracks, {
    required int index,
    Duration position = Duration.zero,
    bool shuffle = false,
    RepeatMode repeat = RepeatMode.off,
    List<int>? order,
    List<int> nextUp = const [],
    int? anchor,
  }) async {
    restores.add(
      _RestoreCall(
        tracks,
        index,
        position,
        shuffle,
        repeat,
        order,
        nextUp,
        anchor,
      ),
    );
  }
}

/// A real QueueStore over mock prefs that also counts writes.
class _CountingStore extends QueueStore {
  _CountingStore(super.prefs);

  int queueSaves = 0;
  int clears = 0;
  final positions = <Duration>[];
  List<String>? lastIds;
  int? lastIndex;

  @override
  Future<void> saveQueue({
    required List<String> ids,
    required int index,
    required bool shuffle,
    required RepeatMode repeat,
    List<int>? order,
    List<int> next = const [],
    int? anchor,
  }) {
    queueSaves++;
    lastIds = ids;
    lastIndex = index;
    return super.saveQueue(
      ids: ids,
      index: index,
      shuffle: shuffle,
      repeat: repeat,
      order: order,
      next: next,
      anchor: anchor,
    );
  }

  @override
  Future<void> savePosition(Duration position) {
    positions.add(position);
    return super.savePosition(position);
  }

  @override
  Future<void> clear() {
    clears++;
    return super.clear();
  }
}

class _ThrowingRepo extends Fake implements LibraryRepository {
  @override
  Future<List<Track>> tracksByIds(Iterable<String> ids) async =>
      throw StateError('db gone');
}

class _UnusedRepo extends Fake implements LibraryRepository {}

PlayerSnapshot _snap(
  List<int> nums, {
  int? index = 0,
  bool playing = false,
  Duration position = Duration.zero,
  bool shuffle = false,
  RepeatMode repeat = RepeatMode.off,
}) => PlayerSnapshot(
  queue: [for (final n in nums) _track(n)],
  index: nums.isEmpty ? null : index,
  playing: playing,
  position: position,
  shuffle: shuffle,
  repeat: repeat,
);

Future<_CountingStore> _store([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return _CountingStore(await SharedPreferences.getInstance());
}

void main() {
  group('restore', () {
    late LibraryRepository repo;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      repo = await LibraryRepository.open(path: inMemoryDatabasePath);
      await repo.upsertTracks([
        for (final n in [1, 2, 4, 5]) _track(n),
      ]);
    });

    tearDown(() => repo.close());

    test('resolves ids, drops missing ones and re-maps the index', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(1), _id(2), _id(3), _id(4), _id(5)],
        QueueStore.indexKey: 3, // song 4
        QueueStore.positionKey: 72000,
        QueueStore.shuffleKey: true,
        QueueStore.repeatKey: RepeatMode.all.index,
      });
      final player = _FakePlayer();
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();

      expect(player.restores, hasLength(1));
      final call = player.restores.single;
      expect(
        [for (final t in call.tracks) t.id],
        [_id(1), _id(2), _id(4), _id(5)],
      );
      expect(call.index, 2);
      expect(call.tracks[call.index].id, _id(4));
      expect(call.position, const Duration(seconds: 72));
      expect(call.shuffle, isTrue);
      expect(call.repeat, RepeatMode.all);
    });

    test('re-maps the saved order, Playing Next and anchor', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(1), _id(2), _id(3), _id(4), _id(5)],
        QueueStore.indexKey: 3, // song 4 (a Playing Next song that plays)
        QueueStore.orderKey: ['1', '0', '2', '4'], // 3 (song 4) not in order
        QueueStore.nextKey: ['2'], // song 3, gone from the library
        QueueStore.anchorKey: 1,
      });
      final player = _FakePlayer();
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();
      final call = player.restores.single;
      // Survivors: 1, 2, 4, 5 -> indices 0..3.
      expect(call.index, 2);
      expect(call.order, [1, 0, 3]);
      expect(call.nextUp, isEmpty);
      expect(call.anchor, 1);
    });

    test('a queue saved without an order restores plain', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(1), _id(2)],
        QueueStore.indexKey: 0,
      });
      final player = _FakePlayer();
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();
      expect(player.restores.single.order, isNull);
      expect(player.restores.single.nextUp, isEmpty);
    });

    test('a vanished current track maps to the next survivor', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(1), _id(3), _id(4)],
        QueueStore.indexKey: 1, // song 3, not in the library
        QueueStore.positionKey: 5000,
      });
      final player = _FakePlayer();
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();
      final call = player.restores.single;
      expect(call.tracks[call.index].id, _id(4));
      expect(call.position, Duration.zero);
    });

    test('a vanished last track falls back to index 0', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(1), _id(2), _id(3)],
        QueueStore.indexKey: 2,
      });
      final player = _FakePlayer();
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();
      expect(player.restores.single.index, 0);
    });

    test('does nothing when the player already has a queue', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(1)],
        QueueStore.indexKey: 0,
      });
      final player = _FakePlayer(initial: _snap([2]));
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();
      expect(player.restores, isEmpty);
    });

    test('does nothing when nothing is saved', () async {
      final store = await _store();
      final player = _FakePlayer();
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();
      expect(player.restores, isEmpty);
    });

    test('an all-missing queue clears the store', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(3), _id(9)],
        QueueStore.indexKey: 0,
      });
      final player = _FakePlayer();
      await QueuePersistence(
        player: player,
        store: store,
        repo: repo,
      ).restore();
      expect(player.restores, isEmpty);
      expect(store.clears, 1);
      expect(store.load(), isNull);
    });

    test('a failure is swallowed', () async {
      final store = await _store({
        QueueStore.idsKey: [_id(1)],
        QueueStore.indexKey: 0,
      });
      final player = _FakePlayer();
      await expectLater(
        QueuePersistence(
          player: player,
          store: store,
          repo: _ThrowingRepo(),
        ).restore(),
        completes,
      );
      expect(player.restores, isEmpty);
      expect(store.load(), isNotNull);
    });
  });

  group('start', () {
    testWidgets('five rapid changes write the queue once', (tester) async {
      final store = await _store();
      final player = _FakePlayer();
      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();

      for (var i = 1; i <= 5; i++) {
        player.emit(_snap([for (var n = 1; n <= i; n++) n]));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(store.queueSaves, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(store.queueSaves, 1);
      expect(store.lastIds, [_id(1), _id(2), _id(3), _id(4), _id(5)]);
      expect(store.lastIndex, 0);
      q.dispose();
    });

    testWidgets('index, shuffle and repeat changes are saved', (tester) async {
      final store = await _store();
      final player = _FakePlayer(initial: _snap([1, 2, 3]));
      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();
      player.emit(
        _snap([1, 2, 3], index: 2, shuffle: true, repeat: RepeatMode.one),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(store.queueSaves, 1);
      final saved = store.load()!;
      expect(saved.index, 2);
      expect(saved.shuffle, isTrue);
      expect(saved.repeat, RepeatMode.one);
      // Same structure again: no further write.
      player.emit(
        _snap(
          [1, 2, 3],
          index: 2,
          shuffle: true,
          repeat: RepeatMode.one,
          position: const Duration(seconds: 3),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(store.queueSaves, 1);
      q.dispose();
    });

    testWidgets('position every 10 s only while playing, and on pause', (
      tester,
    ) async {
      final store = await _store();
      final player = _FakePlayer(initial: _snap([1, 2]));
      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();

      // Paused: no position writes, however many ticks.
      for (var s = 1; s <= 20; s++) {
        player.emit(_snap([1, 2], position: Duration(seconds: s)));
      }
      await tester.pump(const Duration(seconds: 25));
      expect(store.positions, isEmpty);

      player.emit(_snap([1, 2], playing: true));
      await tester.pump();
      // Position ticks while playing do not write by themselves.
      for (var s = 1; s <= 9; s++) {
        player.emit(
          _snap([1, 2], playing: true, position: Duration(seconds: s)),
        );
        await tester.pump(const Duration(seconds: 1));
      }
      expect(store.positions, isEmpty);
      player.emit(
        _snap([1, 2], playing: true, position: const Duration(seconds: 10)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(store.positions, [const Duration(seconds: 10)]);
      player.emit(
        _snap([1, 2], playing: true, position: const Duration(seconds: 20)),
      );
      await tester.pump(const Duration(seconds: 10));
      expect(store.positions, hasLength(2));

      player.emit(_snap([1, 2], position: const Duration(seconds: 23)));
      await tester.pump();
      expect(store.positions.last, const Duration(seconds: 23));
      final count = store.positions.length;
      await tester.pump(const Duration(seconds: 30));
      expect(store.positions, hasLength(count));
      q.dispose();
    });

    testWidgets('a track change writes position 0', (tester) async {
      final store = await _store();
      final player = _FakePlayer(
        initial: _snap(
          [1, 2],
          playing: true,
          position: const Duration(seconds: 50),
        ),
      );
      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();
      player.emit(_snap([1, 2], index: 1, playing: true));
      await tester.pump();
      expect(store.positions, [Duration.zero]);
      q.dispose();
    });

    testWidgets('the startup empty snapshot does not clear', (tester) async {
      final store = await _store({
        QueueStore.idsKey: [_id(1)],
        QueueStore.indexKey: 0,
      });
      final player = _FakePlayer();
      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();
      player.emit(const PlayerSnapshot());
      await tester.pump(const Duration(seconds: 5));
      expect(store.clears, 0);
      expect(store.queueSaves, 0);
      expect(store.load()!.ids, [_id(1)]);
      q.dispose();
    });

    testWidgets('emptying after a non-empty session clears', (tester) async {
      final store = await _store();
      final player = _FakePlayer();
      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();
      player.emit(_snap([1, 2]));
      await tester.pump(const Duration(seconds: 2));
      expect(store.load(), isNotNull);

      player.emit(_snap([1, 2, 3]));
      await tester.pump(const Duration(milliseconds: 100));
      player.emit(const PlayerSnapshot()); // log out / playQueue([])
      await tester.pump(const Duration(seconds: 2));
      expect(store.clears, 1);
      expect(store.load(), isNull);
      // The pending debounced save was cancelled, so nothing came back.
      expect(store.queueSaves, 1);
      q.dispose();
    });

    testWidgets('restore and start work again after a dispose', (tester) async {
      final store = await _store();
      final player = _FakePlayer();
      final first = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();
      first.dispose();

      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      );
      await q.restore();
      q.start();
      await tester.pump();
      player.emit(_snap([1, 2]));
      await tester.pump(const Duration(seconds: 2));
      expect(store.queueSaves, 1, reason: 'the reused object must save');
      q.dispose();
    });

    testWidgets('dispose flushes a pending save and stops listening', (
      tester,
    ) async {
      final store = await _store();
      final player = _FakePlayer();
      final q = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
      )..start();
      await tester.pump();
      player.emit(_snap([4]));
      await tester.pump();
      q.dispose();
      expect(store.queueSaves, 1);
      player.emit(_snap([4, 5]));
      await tester.pump(const Duration(seconds: 2));
      expect(store.queueSaves, 1);
    });
  });

  test(
    'saves the order and Playing Next without played Playing Next songs',
    () async {
      final store = await _store();
      final player = _FakePlayer();
      final persistence = QueuePersistence(
        player: player,
        store: store,
        repo: _UnusedRepo(),
        debounce: Duration.zero,
      )..start();
      // Queue indices: 0..2 source, 3 an old Playing Next song (played, dead),
      // 4 a waiting Playing Next song. Playing song 1.
      player.emit(
        PlayerSnapshot(
          queue: [
            for (final n in [1, 2, 3, 4, 5]) _track(n),
          ],
          index: 0,
        ),
      );
      player.emit(
        PlayerSnapshot(
          queue: [
            for (final n in [1, 2, 3, 4, 5]) _track(n),
          ],
          index: 1,
          order: const [0, 1, 2],
          nextUp: const [4],
          anchor: 1,
          shuffle: true,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final saved = store.load()!;
      expect(saved.ids, [_id(1), _id(2), _id(3), _id(5)]);
      expect(saved.index, 1);
      expect(saved.order, [0, 1, 2]);
      expect(saved.next, [3]);
      expect(saved.anchor, 1);
      expect(saved.shuffle, isTrue);
      persistence.dispose();
    },
  );
}
