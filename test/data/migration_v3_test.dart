import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';

/// The v2 schema exactly as it shipped (v1 tables, downloaded_at and the v2
/// tables), copied here so the test keeps proving the upgrade.
Future<void> _createV2(Database db) async {
  await db.execute('''
    CREATE TABLE tracks (
      id TEXT PRIMARY KEY, chat_id INTEGER NOT NULL, message_id INTEGER NOT NULL,
      file_id INTEGER NOT NULL, remote_unique_id TEXT NOT NULL, title TEXT NOT NULL,
      artist TEXT NOT NULL, album TEXT NOT NULL, genre TEXT NOT NULL, year INTEGER,
      track_number INTEGER, duration_ms INTEGER NOT NULL, file_size INTEGER NOT NULL,
      mime_type TEXT NOT NULL, file_name TEXT NOT NULL, local_path TEXT,
      cover_path TEXT, date_added INTEGER NOT NULL,
      tags_read INTEGER NOT NULL DEFAULT 0, play_count INTEGER NOT NULL DEFAULT 0,
      last_played INTEGER, favorite INTEGER NOT NULL DEFAULT 0, downloaded_at INTEGER
    )
  ''');
  await db.execute('CREATE INDEX idx_tracks_artist ON tracks(artist COLLATE NOCASE)');
  await db.execute('CREATE INDEX idx_tracks_album ON tracks(album COLLATE NOCASE)');
  await db.execute('CREATE INDEX idx_tracks_genre ON tracks(genre COLLATE NOCASE)');
  await db.execute('CREATE INDEX idx_tracks_chat ON tracks(chat_id)');
  await db.execute('CREATE INDEX idx_tracks_remote_unique ON tracks(remote_unique_id)');
  await db.execute('''
    CREATE TABLE source_chats (
      chat_id INTEGER PRIMARY KEY, title TEXT NOT NULL, last_synced INTEGER
    )
  ''');
  await db.execute('''
    CREATE TABLE playlists (
      id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE playlist_tracks (
      playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
      track_id TEXT NOT NULL, position INTEGER NOT NULL, added_at INTEGER NOT NULL,
      PRIMARY KEY (playlist_id, track_id)
    )
  ''');
  await db.execute(
      'CREATE INDEX idx_playlist_tracks_order ON playlist_tracks(playlist_id, position)');
  await db.execute('''
    CREATE TABLE lyrics (
      track_id TEXT PRIMARY KEY, source TEXT NOT NULL, synced_lrc TEXT, plain TEXT,
      instrumental INTEGER NOT NULL DEFAULT 0, fetched_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE track_exports (
      track_id TEXT PRIMARY KEY, uri TEXT NOT NULL, relative_path TEXT NOT NULL,
      exported_at INTEGER NOT NULL
    )
  ''');
}

/// The v1 schema as shipped before v2.
Future<void> _createV1(Database db) async {
  await db.execute('''
    CREATE TABLE tracks (
      id TEXT PRIMARY KEY, chat_id INTEGER NOT NULL, message_id INTEGER NOT NULL,
      file_id INTEGER NOT NULL, remote_unique_id TEXT NOT NULL, title TEXT NOT NULL,
      artist TEXT NOT NULL, album TEXT NOT NULL, genre TEXT NOT NULL, year INTEGER,
      track_number INTEGER, duration_ms INTEGER NOT NULL, file_size INTEGER NOT NULL,
      mime_type TEXT NOT NULL, file_name TEXT NOT NULL, local_path TEXT,
      cover_path TEXT, date_added INTEGER NOT NULL,
      tags_read INTEGER NOT NULL DEFAULT 0, play_count INTEGER NOT NULL DEFAULT 0,
      last_played INTEGER, favorite INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE source_chats (
      chat_id INTEGER PRIMARY KEY, title TEXT NOT NULL, last_synced INTEGER
    )
  ''');
}

Future<List<String>> _columns(Database db, String table) async =>
    [for (final r in await db.rawQuery('PRAGMA table_info($table)')) r['name'] as String];

Future<Set<String>> _names(Database db, String type) async => {
      for (final r in await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = ?", [type]))
        r['name'] as String,
    };

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tg_music_v3'));
  tearDown(() => dir.deleteSync(recursive: true));

  Map<String, Object?> track(String id,
          {int? lastPlayed, bool favorite = false}) =>
      {
        'id': id,
        'chat_id': 1,
        'message_id': 10,
        'file_id': 100,
        'remote_unique_id': 'ru_$id',
        'title': 'Song $id',
        'artist': 'Artist',
        'album': 'Album',
        'genre': 'Rock',
        'duration_ms': 180000,
        'file_size': 1000,
        'mime_type': 'audio/mpeg',
        'file_name': '$id.mp3',
        'date_added': 1000,
        'last_played': lastPlayed,
        'favorite': favorite ? 1 : 0,
      };

  test('a v2 database upgrades to v3 with rows, backfill and indexes intact',
      () async {
    final path = p.join(dir.path, 'tg_music.db');
    final v2 = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) async {
          await _createV2(db);
          await db.insert('source_chats', {'chat_id': 1, 'title': 'Chat'});
          await db.insert('tracks',
              track('1_10', lastPlayed: 5000, favorite: true));
          await db.insert('tracks', track('1_11'));
          await db.insert('tracks', track('1_12', favorite: true));
          await db.insert('lyrics', {
            'track_id': '1_10',
            'source': 'lrclib',
            'plain': 'la la',
            'instrumental': 0,
            'fetched_at': 1,
          });
        },
      ),
    );
    await v2.close();

    final before = DateTime.now().millisecondsSinceEpoch;
    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    final db = repo.database;
    final after = DateTime.now().millisecondsSinceEpoch;

    final tables = await _names(db, 'table');
    expect(tables, containsAll(['plays', 'search_history']));
    expect(await _names(db, 'index'),
        containsAll(['idx_plays_track', 'idx_plays_time']));

    expect(await _columns(db, 'lyrics'), contains('offset_ms'));
    final lyric = (await db.query('lyrics')).single;
    expect(lyric['offset_ms'], 0);
    expect(lyric['plain'], 'la la');

    expect(await _columns(db, 'tracks'), containsAll(['hidden_at', 'favorited_at']));
    final rows = await db.query('tracks', orderBy: 'id');
    expect(rows.map((r) => r['hidden_at']), [null, null, null]);

    // favorited_at backfill: a liked track takes its last play as the like
    // time; with no play it takes the upgrade time; other tracks stay unset.
    final likes = {
      for (final r in rows) r['id'] as String: r['favorited_at'] as int?,
    };
    expect(likes['1_10'], 5000);
    expect(likes['1_12'], inInclusiveRange(before, after));
    expect(likes['1_11'], isNull);
    final liked = await repo.likedTracks();
    // Newest like first: the upgrade-time like beats the one from play 5000.
    expect(liked.map((t) => t.id), ['1_12', '1_10']);

    // One backfilled play for the track with last_played, none for the other.
    final plays = await db.query('plays');
    expect(plays, hasLength(1));
    expect(plays.single['track_id'], '1_10');
    expect(plays.single['played_at'], 5000);
    expect(plays.single['listened_ms'], 0);

    // Old rows and counts intact.
    final t = (await repo.trackById('1_10'))!;
    expect(t.title, 'Song 1_10');
    expect(t.playCount, 0);
    expect((await repo.sourceChats()).single.title, 'Chat');
  });

  test('a v1 database upgrades straight to v3', () async {
    final path = p.join(dir.path, 'tg_music.db');
    final v1 = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await _createV1(db);
          await db.insert('tracks', track('1_10'));
        },
      ),
    );
    await v1.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    final db = repo.database;

    expect(await _names(db, 'table'), containsAll(['plays', 'search_history', 'playlists']));
    expect(await _columns(db, 'lyrics'), contains('offset_ms'));
    expect(await _columns(db, 'tracks'), contains('hidden_at'));
    expect(await db.query('plays'), isEmpty);
    expect((await repo.trackById('1_10'))!.title, 'Song 1_10');
  });

  test('a fresh database has favorited_at exactly once', () async {
    final path = p.join(dir.path, 'fresh_fav.db');
    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    final cols = await _columns(repo.database, 'tracks');
    expect(cols.where((c) => c == 'favorited_at'), hasLength(1));
  });

  test('a fresh database has offset_ms and hidden_at exactly once', () async {
    final path = p.join(dir.path, 'fresh.db');
    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    final db = repo.database;

    final tracks = await _columns(db, 'tracks');
    expect(tracks.where((c) => c == 'hidden_at'), hasLength(1));
    final lyrics = await _columns(db, 'lyrics');
    expect(lyrics.where((c) => c == 'offset_ms'), hasLength(1));
    expect(await _columns(db, 'plays'),
        containsAll(['track_id', 'played_at', 'listened_ms', 'completed']));
    expect(await _columns(db, 'search_history'), containsAll(['query', 'used_at']));
  });
}
