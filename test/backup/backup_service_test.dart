import 'dart:convert';
import 'dart:io' show Directory, gzip;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/backup/backup_service.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int messageId) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId * 10,
  remoteUniqueId: 'ru_1_$messageId',
  title: 'Song $messageId',
  artist: 'Artist',
  album: 'Album',
  genre: 'Rock',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$messageId.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

Uint8List _pack(Object doc) =>
    Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(doc))));

Map<String, Object?> _unpack(Uint8List bytes) =>
    jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, Object?>;

/// Fills [repo] with one of everything a backup carries.
Future<void> _seed(LibraryRepository repo) async {
  final db = repo.database;
  await db.insert('playlists', {
    'id': 4,
    'name': 'Road Trip',
    'created_at': 10,
    'updated_at': 20,
  });
  await db.insert('playlists', {
    'id': 9,
    'name': 'Calm',
    'created_at': 30,
    'updated_at': 40,
  });
  for (final (pos, id) in [(0, '1_3'), (1, '1_1'), (2, '1_2')]) {
    await db.insert('playlist_tracks', {
      'playlist_id': 4,
      'track_id': id,
      'position': pos,
      'added_at': 5,
    });
  }
  await db.insert('playlist_tracks', {
    'playlist_id': 9,
    'track_id': '1_2',
    'position': 0,
    'added_at': 6,
  });
  await db.insert('plays', {
    'track_id': '1_1',
    'played_at': 100,
    'listened_ms': 9000,
    'completed': 1,
  });
  await db.insert('plays', {
    'track_id': '1_2',
    'played_at': 200,
    'listened_ms': 4000,
    'completed': 0,
  });
  await db.insert('search_history', {'query': 'daft', 'used_at': 50});
  await db.update(
    'tracks',
    {'favorite': 1},
    where: 'id IN (?, ?)',
    whereArgs: ['1_1', '1_3'],
  );
  await db.update(
    'tracks',
    {'play_count': 4, 'last_played': 200},
    where: 'id = ?',
    whereArgs: ['1_2'],
  );
  await db.insert('lyrics', {
    'track_id': '1_1',
    'source': 'lrclib',
    'synced_lrc': '[00:01.00]hi',
    'fetched_at': 77,
    'offset_ms': 500,
  });
  await db.insert('lyrics', {
    'track_id': '1_3',
    'source': 'none',
    'fetched_at': 0,
    'offset_ms': -250,
  });
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  var dbCounter = 0;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('backup_test');
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  /// A file-backed repo so each test gets a separate database.
  Future<LibraryRepository> openRepo({
    List<int> tracks = const [1, 2, 3],
  }) async {
    final repo = await LibraryRepository.open(
      path: p.join(tmp.path, 'db${dbCounter++}.sqlite'),
    );
    await repo.upsertTracks([for (final m in tracks) _track(m)]);
    return repo;
  }

  final fixedNow = DateTime(2026, 3, 7, 15, 30);

  test('round trip restores playlists, history, favorites, stats, offsets and prefs', () async {
    SharedPreferences.setMockInitialValues({
      'eq_enabled': true,
      'fade': 3,
      'speed': 1.25,
      'theme': 'dark',
      'chips': ['a', 'b'],
      'queue_ids': ['1_1'],
      'queue_index': 2,
    });
    final prefs = await SharedPreferences.getInstance();
    final source = await openRepo();
    await _seed(source);
    final bytes = await BackupService(
      source,
      prefs,
      now: () => fixedNow,
    ).buildBackup();
    await source.close();

    final doc = _unpack(bytes);
    expect(doc['format'], 'tg_music_backup');
    expect(doc['version'], 1);
    expect(doc['schema'], 3);
    expect(doc['createdAt'], fixedNow.millisecondsSinceEpoch);
    final prefsDoc = doc['prefs'] as Map<String, Object?>;
    expect(prefsDoc.keys.any((k) => k.startsWith('queue_')), isFalse);
    expect(prefsDoc['speed'], {'t': 'double', 'v': 1.25});
    expect(prefsDoc['chips'], {
      't': 'stringList',
      'v': ['a', 'b'],
    });

    SharedPreferences.setMockInitialValues({'queue_index': 7});
    final freshPrefs = await SharedPreferences.getInstance();
    final target = await openRepo();
    final service = BackupService(target, freshPrefs);
    final summary = await service.restore(bytes);

    expect(summary.playlists, 2);
    expect(summary.playlistTracks, 4);
    expect(summary.plays, 2);
    expect(summary.searches, 1);
    expect(summary.favorites, 2);
    expect(summary.skippedFavorites, 0);
    expect(summary.settings, 5);
    expect(summary.lyricsOffsets, 2);

    final db = target.database;
    expect(await db.query('playlists', orderBy: 'id'), [
      {'id': 4, 'name': 'Road Trip', 'created_at': 10, 'updated_at': 20},
      {'id': 9, 'name': 'Calm', 'created_at': 30, 'updated_at': 40},
    ]);
    final order = await db.query(
      'playlist_tracks',
      columns: ['track_id'],
      where: 'playlist_id = 4',
      orderBy: 'position',
    );
    expect(order.map((r) => r['track_id']), ['1_3', '1_1', '1_2']);
    expect(
      await db.query(
        'plays',
        columns: ['track_id', 'played_at', 'listened_ms', 'completed'],
        orderBy: 'played_at',
      ),
      [
        {
          'track_id': '1_1',
          'played_at': 100,
          'listened_ms': 9000,
          'completed': 1,
        },
        {
          'track_id': '1_2',
          'played_at': 200,
          'listened_ms': 4000,
          'completed': 0,
        },
      ],
    );
    expect(await db.query('search_history'), [
      {'query': 'daft', 'used_at': 50},
    ]);
    final favs = await db.query(
      'tracks',
      columns: ['id'],
      where: 'favorite = 1',
      orderBy: 'id',
    );
    expect(favs.map((r) => r['id']), ['1_1', '1_3']);
    final stats = await db.query(
      'tracks',
      columns: ['play_count', 'last_played'],
      where: "id = '1_2'",
    );
    expect(stats.single, {'play_count': 4, 'last_played': 200});
    final lyrics = await db.query(
      'lyrics',
      columns: ['track_id', 'source', 'fetched_at', 'offset_ms'],
      orderBy: 'track_id',
    );
    expect(lyrics, [
      {'track_id': '1_1', 'source': 'none', 'fetched_at': 0, 'offset_ms': 500},
      {'track_id': '1_3', 'source': 'none', 'fetched_at': 0, 'offset_ms': -250},
    ]);

    expect(freshPrefs.getBool('eq_enabled'), isTrue);
    expect(freshPrefs.getInt('fade'), 3);
    expect(freshPrefs.getDouble('speed'), 1.25);
    expect(freshPrefs.getString('theme'), 'dark');
    expect(freshPrefs.getStringList('chips'), ['a', 'b']);
    expect(freshPrefs.getStringList('queue_ids'), isNull);
    expect(freshPrefs.getInt('queue_index'), 7);

    // A playlist created after the restore gets a fresh id.
    final newId = await db.insert('playlists', {
      'name': 'New',
      'created_at': 1,
      'updated_at': 1,
    });
    expect(newId, greaterThan(9));
    await target.close();
  });

  test(
    'restore updates an existing lyrics row offset and keeps its lyrics',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = await openRepo();
      await repo.database.insert('lyrics', {
        'track_id': '1_1',
        'source': 'lrclib',
        'plain': 'words',
        'fetched_at': 77,
      });
      await BackupService(repo, prefs).restore(
        _pack({
          'format': 'tg_music_backup',
          'version': 1,
          'lyrics_offsets': [
            {'track_id': '1_1', 'offset_ms': 300},
          ],
        }),
      );
      final row = (await repo.database.query('lyrics')).single;
      expect(row['source'], 'lrclib');
      expect(row['plain'], 'words');
      expect(row['fetched_at'], 77);
      expect(row['offset_ms'], 300);
      await repo.close();
    },
  );

  test(
    'restore replaces playlists, plays and searches instead of merging',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = await openRepo();
      await _seed(repo);
      await BackupService(repo, prefs).restore(
        _pack({
          'format': 'tg_music_backup',
          'version': 1,
          'playlists': [
            {'id': 1, 'name': 'Only', 'created_at': 0, 'updated_at': 0},
          ],
          'playlist_tracks': [
            {'playlist_id': 1, 'track_id': '1_2', 'position': 0, 'added_at': 0},
          ],
          'plays': [],
          'search_history': [],
          'prefs': {},
        }),
      );
      final db = repo.database;
      expect((await db.query('playlists')).map((r) => r['name']), ['Only']);
      expect((await db.query('playlist_tracks')).length, 1);
      expect(await db.query('plays'), isEmpty);
      expect(await db.query('search_history'), isEmpty);
      await repo.close();
    },
  );

  test(
    'favorites for unknown tracks are counted as skipped, not inserted',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = await openRepo(tracks: [1]);
      final summary = await BackupService(repo, prefs).restore(
        _pack({
          'format': 'tg_music_backup',
          'version': 1,
          'favorites': ['1_1', '1_8', '1_9'],
          'track_stats': [
            {'track_id': '1_9', 'play_count': 3, 'last_played': 5},
          ],
        }),
      );
      expect(summary.favorites, 1);
      expect(summary.skippedFavorites, 2);
      final ids = await repo.database.query('tracks', columns: ['id']);
      expect(ids.map((r) => r['id']), ['1_1']);
      await repo.close();
    },
  );

  test('bad files throw FormatException with a clear message', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = await openRepo();
    final service = BackupService(repo, prefs);

    Matcher msg(String m) =>
        throwsA(isA<FormatException>().having((e) => e.message, 'message', m));
    const notOurs = 'This is not a TG Music backup';

    await expectLater(
      service.inspect(Uint8List.fromList(utf8.encode('plain text'))),
      msg(notOurs),
    );
    await expectLater(
      service.inspect(Uint8List.fromList(gzip.encode(utf8.encode('{nope')))),
      msg(notOurs),
    );
    await expectLater(
      service.inspect(_pack({'format': 'something_else', 'version': 1})),
      msg(notOurs),
    );
    await expectLater(service.inspect(_pack([1, 2])), msg(notOurs));
    await expectLater(
      service.inspect(_pack({'format': 'tg_music_backup', 'version': 2})),
      msg('This backup was made by a newer app version'),
    );
    await expectLater(
      service.restore(_pack({'format': 'tg_music_backup', 'version': 2})),
      msg('This backup was made by a newer app version'),
    );
    await repo.close();
  });

  test('inspect counts without writing', () async {
    SharedPreferences.setMockInitialValues({'a': true});
    final prefs = await SharedPreferences.getInstance();
    final repo = await openRepo();
    await _seed(repo);
    final service = BackupService(repo, prefs);
    final bytes = await service.buildBackup();
    await repo.database.delete('plays');
    final summary = await service.inspect(bytes);
    expect(summary.playlists, 2);
    expect(summary.plays, 2);
    expect(summary.favorites, 2);
    expect(summary.settings, 1);
    expect(await repo.database.query('plays'), isEmpty);
    await repo.close();
  });

  test('a failing restore leaves existing data unchanged', () async {
    SharedPreferences.setMockInitialValues({'theme': 'light'});
    final prefs = await SharedPreferences.getInstance();
    final repo = await openRepo();
    await _seed(repo);
    final service = BackupService(repo, prefs);
    await expectLater(
      service.restore(
        _pack({
          'format': 'tg_music_backup',
          'version': 1,
          'playlists': [
            {'id': 1, 'name': 'Fine', 'created_at': 0, 'updated_at': 0},
          ],
          'plays': [
            {'track_id': '1_1', 'played_at': 'not a number', 'listened_ms': 0},
          ],
          'favorites': [42],
          'prefs': {
            'theme': {'t': 'string', 'v': 'dark'},
          },
        }),
      ),
      throwsA(anything),
    );
    final db = repo.database;
    expect((await db.query('playlists', orderBy: 'id')).map((r) => r['name']), [
      'Road Trip',
      'Calm',
    ]);
    expect((await db.query('plays')).length, 2);
    expect((await db.query('search_history')).length, 1);
    expect(prefs.getString('theme'), 'light');
    await repo.close();
  });

  test('suggested file name uses the local date', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = await openRepo(tracks: []);
    final service = BackupService(repo, prefs, now: () => fixedNow);
    expect(service.suggestedFileName(), 'tg-music-backup-2026-03-07.tgmbackup');
    await repo.close();
  });

  test('favorites are exported oldest like first and restored in that order',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final source = await openRepo();
    for (final (id, at) in [('1_3', 300), ('1_1', 100), ('1_2', 200)]) {
      await source.database.update(
        'tracks',
        {'favorite': 1, 'favorited_at': at},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    final bytes = await BackupService(source, prefs, now: () => fixedNow)
        .buildBackup();
    await source.close();
    expect(_unpack(bytes)['favorites'], ['1_1', '1_2', '1_3']);

    final target = await openRepo();
    final summary = await BackupService(target, prefs, now: () => fixedNow)
        .restore(bytes);
    expect(summary.favorites, 3);
    final liked = await target.likedTracks();
    expect(liked.map((t) => t.id), ['1_3', '1_2', '1_1']);
    await target.close();
  });

  test('restore keeps the like time a track already has', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final target = await openRepo();
    await target.database.update(
      'tracks',
      {'favorite': 1, 'favorited_at': 5},
      where: 'id = ?',
      whereArgs: ['1_2'],
    );
    await BackupService(target, prefs, now: () => fixedNow).restore(
      _pack({
        'format': 'tg_music_backup',
        'version': 1,
        'favorites': ['1_1', '1_2'],
      }),
    );
    final times = {
      for (final r in await target.database.query('tracks',
          columns: ['id', 'favorited_at']))
        r['id'] as String: r['favorited_at'] as int?,
    };
    expect(times['1_2'], 5);
    // Oldest of the two gets the earlier of the two synthetic times.
    expect(times['1_1'], fixedNow.millisecondsSinceEpoch - 2);
    expect(times['1_3'], isNull);
    await target.close();
  });

  test('restore replaces play counts: tracks missing from the backup reset',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final target = await openRepo();
    await target.database.update(
      'tracks',
      {'play_count': 7, 'last_played': 99},
      where: 'id = ?',
      whereArgs: ['1_1'],
    );
    await BackupService(target, prefs).restore(
      _pack({
        'format': 'tg_music_backup',
        'version': 1,
        'track_stats': [
          {'track_id': '1_2', 'play_count': 4, 'last_played': 200},
        ],
      }),
    );
    final rows = await target.database.query('tracks',
        columns: ['id', 'play_count', 'last_played'], orderBy: 'id');
    expect(rows, [
      {'id': '1_1', 'play_count': 0, 'last_played': null},
      {'id': '1_2', 'play_count': 4, 'last_played': 200},
      {'id': '1_3', 'play_count': 0, 'last_played': null},
    ]);
    await target.close();
  });

  test('allow_chat_delete is device state: not exported, not restored',
      () async {
    SharedPreferences.setMockInitialValues({
      'allow_chat_delete': true,
      'theme': 'dark',
    });
    final prefs = await SharedPreferences.getInstance();
    final repo = await openRepo();
    final service = BackupService(repo, prefs);
    final bytes = await service.buildBackup();
    final prefsDoc = _unpack(bytes)['prefs'] as Map<String, Object?>;
    expect(prefsDoc.containsKey('allow_chat_delete'), isFalse);
    expect(prefsDoc.containsKey('theme'), isTrue);
    expect((await service.inspect(bytes)).settings, 1);

    SharedPreferences.setMockInitialValues({});
    final fresh = await SharedPreferences.getInstance();
    final summary = await BackupService(repo, fresh).restore(_pack({
      'format': 'tg_music_backup',
      'version': 1,
      'prefs': {
        'allow_chat_delete': {'t': 'bool', 'v': true},
        'theme': {'t': 'string', 'v': 'dark'},
      },
    }));
    expect(summary.settings, 1);
    expect(fresh.getBool('allow_chat_delete'), isNull);
    expect(fresh.getString('theme'), 'dark');
    await repo.close();
  });
}
