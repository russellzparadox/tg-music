import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/home_dao.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/yt_cache_dao.dart';
import 'package:tg_music/platform/network_status.dart';
import 'package:tg_music/state/home_providers.dart';
import 'package:tg_music/state/providers.dart';

Track _track(int i, {String source = 'telegram'}) => Track(
  id: source == 'youtube' ? 'yt:v$i' : Track.makeId(1, i),
  chatId: 1,
  messageId: i,
  fileId: i,
  remoteUniqueId: 'ru_$i',
  title: 'Song $i',
  artist: 'Artist ${i % 50}',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$i.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * i),
  source: source,
);

/// A library as schema v12 left it: rows with no computed search key, no
/// yt_cache table. Opening it runs the v13 upgrade and the startup work.
Future<void> _writeV12Library(String path) async {
  final fresh = await LibraryRepository.open(path: path);
  for (var i = 0; i < 1200; i += 300) {
    await fresh.upsertTracks([for (var j = i; j < i + 300; j++) _track(j)]);
  }
  await fresh.upsertTracks([
    for (var j = 0; j < 40; j++) _track(5000 + j, source: 'youtube'),
  ]);
  await fresh.database.execute('DROP TABLE IF EXISTS yt_cache');
  await fresh.database.execute("UPDATE tracks SET search_key = ''");
  await fresh.database.execute('PRAGMA user_version = 12');
  await fresh.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_startup'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('v12 library upgraded to v13: startup work, search and the home lists all complete', () async {
    final path = p.join(dir.path, 'tg_music.db');
    await _writeV12Library(path);

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    final home = HomeDao(repo);
    final cache = YtCacheDao(repo.database);

    // Everything the app starts at once: the open-time key pass (already
    // running inside open), the first Home frame, a search, the library
    // list, a sync write, and the YouTube cache.
    final work = <String, Future<Object?>>{
      'ensureSearchKeys': repo.ensureSearchKeys(),
      'search': repo.search('song 1'),
      'search again': repo.search('artist 3'),
      'recentlyAdded': home.recentlyAdded(),
      'quickPicks': home.quickPicks(),
      'recentlyPlayed': home.recentlyPlayed(),
      'mostPlayed': home.mostPlayed(),
      'forgottenFavorites': home.forgottenFavorites(),
      'tracks': repo.tracks(LibraryQuery(search: 'artist')),
      'upsert during startup': repo.upsertTracks([_track(9000)]),
      'yt cache write': cache.write('home', '{"shelves":[]}'),
      'yt cache read': cache.read('home'),
    };
    for (final entry in work.entries) {
      await expectLater(
        entry.value.timeout(
          const Duration(seconds: 10),
          onTimeout: () => fail('${entry.key} never completed'),
        ),
        completes,
        reason: entry.key,
      );
    }

    await repo.ensureSearchKeys().timeout(const Duration(seconds: 10));
    final dirty = Sqflite.firstIntValue(
      await repo.database.rawQuery(
        "SELECT COUNT(*) FROM tracks WHERE search_key = ''",
      ),
    );
    expect(dirty, 0, reason: 'every row got its search key');

    final found = await repo.search('song 1');
    expect(found.songTotal, greaterThan(0));
    final recent = await home.recentlyAdded();
    expect(recent, isNotEmpty);
  });

  test('a read that runs long is noted in the Diagnostics log', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());

    final before = Diagnostics.lines.length;
    final value = await repo.timedRead('slow.test', () async {
      await Future<void>.delayed(
        LibraryRepository.slowQueryWarning + const Duration(milliseconds: 200),
      );
      return 42;
    });
    expect(value, 42);
    final noted = Diagnostics.lines.skip(before).join('\n');
    expect(noted, contains('[db] slow.test still running after 3 s'));
    expect(noted, contains('[db] slow.test finished after'));
  });

  test('a fast read is not logged', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());

    final before = Diagnostics.lines.length;
    await repo.timedRead('fast.test', () async => 1);
    expect(
      Diagnostics.lines.skip(before).join('\n'),
      isNot(contains('fast.test')),
    );
  });

  test('a platform channel that never answers does not block search or the home lists', () async {
    final path = p.join(dir.path, 'tg_music.db');
    await _writeV12Library(path);
    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());

    // The network channel never replies: its Future stays pending forever.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(NetworkStatus.methodChannelName),
          (_) => Completer<Object?>().future,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(NetworkStatus.methodChannelName),
            null,
          ),
    );

    final container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    final added = await container
        .read(recentlyAddedProvider.future)
        .timeout(const Duration(seconds: 10));
    expect(added, isNotEmpty);
    final quick = await container
        .read(quickPicksProvider.future)
        .timeout(const Duration(seconds: 10));
    expect(quick, isA<List<Track>>());
    final found = await repo
        .search('song 1')
        .timeout(const Duration(seconds: 10));
    expect(found.songTotal, greaterThan(0));
  });
}
