import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/library_search.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/home_dao.dart';
import 'package:tg_music/data/library_repository.dart';

/// Start-up, Home, list and search speed on a library of about 3000 songs and
/// 20000 plays. The bounds are generous (a desktop runs these in tens of ms)
/// so the test stays stable on slow CI machines.
const _tracks = 3000;
const _plays = 20000;
const _bound = Duration(milliseconds: 500);

Track _song(int i) => Track(
  id: Track.makeId(i % 5 + 1, i),
  chatId: i % 5 + 1,
  messageId: i,
  fileId: i * 3,
  remoteUniqueId: 'ru_$i',
  title: 'Song ${i % 1500} part ${i ~/ 1500}',
  artist: 'Artist ${i % 200}',
  album: 'Album ${i % 400}',
  genre: 'Genre ${i % 12}',
  duration: const Duration(minutes: 3),
  fileSize: 1000 + i,
  mimeType: 'audio/mpeg',
  fileName: 'file_$i.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * i),
);

/// A repository of its own, in a temp file. (sqflite shares one database per
/// path, so the in-memory path would hand back the shared library.)
Future<LibraryRepository> _ownRepo(Directory dir, String name) =>
    LibraryRepository.open(path: p.join(dir.path, name));

Future<void> _fill(LibraryRepository repo, List<Track> tracks) async {
  for (var i = 0; i < tracks.length; i += 300) {
    await repo.upsertTracks(
      tracks.sublist(i, (i + 300).clamp(0, tracks.length)),
    );
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LibraryRepository repo;
  late HomeDao dao;
  late List<Track> library;

  late Directory tmp;
  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('tg_music_perf');
    repo = await _ownRepo(tmp, 'library.db');
    library = [for (var i = 0; i < _tracks; i++) _song(i)];
    await _fill(repo, library);
    final rnd = Random(7);
    final now = DateTime.now().millisecondsSinceEpoch;
    await repo.database.transaction((txn) async {
      final batch = txn.batch();
      for (var i = 0; i < _plays; i++) {
        batch.insert('plays', {
          'track_id': library[rnd.nextInt(_tracks)].id,
          'played_at': now - rnd.nextInt(365 * 24 * 3600) * 1000,
          'listened_ms': 120000,
          'completed': 1,
        });
      }
      await batch.commit(noResult: true);
    });
    dao = HomeDao(repo);
  });

  tearDownAll(() async {
    await repo.close();
    tmp.deleteSync(recursive: true);
  });

  /// The best of three runs (the first pays for cold pages).
  Future<Duration> timed(String name, Future<Object?> Function() run) async {
    Duration best = const Duration(days: 1);
    for (var i = 0; i < 3; i++) {
      final sw = Stopwatch()..start();
      await run();
      sw.stop();
      if (sw.elapsed < best) best = sw.elapsed;
    }
    // ignore: avoid_print
    print('PERF $name: ${best.inMilliseconds} ms');
    return best;
  }

  test('startup, Home, lists and search each finish under the bound', () async {
    await timed('ensureSearchKeys', () => repo.ensureSearchKeys());
    final rnd = Random(3);
    final queue = [
      for (var i = 0; i < 2000; i++) library[rnd.nextInt(_tracks)].id,
    ];
    final checks = <String, Future<Object?> Function()>{
      'queue restore (2000 ids)': () => repo.tracksByIds(queue),
      'home.quickPicks': () => dao.quickPicks(),
      'home.recentlyPlayed': () => dao.recentlyPlayed(),
      'home.mostPlayed': () => dao.mostPlayed(),
      'home.forgottenFavorites': () => dao.forgottenFavorites(),
      'home.recentlyAdded': () => dao.recentlyAdded(),
      'search': () => repo.search('song 12', limit: 20),
      'albums': () => repo.groups(GroupField.album),
      'artists': () => repo.groups(GroupField.artist),
      'genres': () => repo.groups(GroupField.genre),
      'songs': () => repo.tracks(const LibraryQuery(search: 'song 12')),
    };
    for (final e in checks.entries) {
      final t = await timed(e.key, e.value);
      expect(t, lessThan(_bound), reason: '${e.key} took $t');
    }
  });

  test('search does not wait for dirty search keys to be built', () async {
    final fresh = await _ownRepo(tmp, 'dirty.db');
    addTearDown(fresh.close);
    await _fill(fresh, [for (var i = 0; i < 1200; i++) _song(i)]);
    Future<int> dirty() async => Sqflite.firstIntValue(
      await fresh.database.rawQuery(
        "SELECT COUNT(*) FROM tracks WHERE search_key = ''",
      ),
    )!;
    expect(await dirty(), greaterThan(0));
    final found = await fresh.search(
      'artist 42',
      sections: {LibrarySection.songs},
    );
    expect(found.songTotal, greaterThan(0));
    // Nothing built the keys: the search matched the dirty rows directly.
    expect(await dirty(), greaterThan(0));
  });

  test('a device sync writes only changed rows and emits one change', () async {
    final fresh = await _ownRepo(tmp, 'sync.db');
    addTearDown(fresh.close);
    final events = <void>[];
    final sub = fresh.changes.listen(events.add);
    addTearDown(sub.cancel);
    final songs = [for (var i = 0; i < 900; i++) _song(i)];

    await fresh.syncDeviceTracks(songs);
    await Future<void>.delayed(Duration.zero);
    expect(events.length, 1);

    events.clear();
    await fresh.syncDeviceTracks(songs);
    await Future<void>.delayed(Duration.zero);
    expect(events, isEmpty, reason: 'an unchanged scan changes nothing');
  });

  test('identical reads in flight run once', () async {
    var runs = 0;
    Future<int> read() => repo.coalesced('probe', () async {
      runs++;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return runs;
    });
    final results = await Future.wait([read(), read(), read()]);
    expect(runs, 1);
    expect(results, [1, 1, 1]);
    // After a write, a new read runs again.
    await repo.setCaption(library.first.id, 'x');
    await read();
    expect(runs, 2);
  });
}
