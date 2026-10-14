import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';

/// The v1 schema exactly as shipped before schema v2, copied here so the test
/// keeps proving the upgrade even after the repository's own DDL changes.
Future<void> _createV1(Database db) async {
  await db.execute('''
    CREATE TABLE tracks (
      id TEXT PRIMARY KEY,
      chat_id INTEGER NOT NULL,
      message_id INTEGER NOT NULL,
      file_id INTEGER NOT NULL,
      remote_unique_id TEXT NOT NULL,
      title TEXT NOT NULL,
      artist TEXT NOT NULL,
      album TEXT NOT NULL,
      genre TEXT NOT NULL,
      year INTEGER,
      track_number INTEGER,
      duration_ms INTEGER NOT NULL,
      file_size INTEGER NOT NULL,
      mime_type TEXT NOT NULL,
      file_name TEXT NOT NULL,
      local_path TEXT,
      cover_path TEXT,
      date_added INTEGER NOT NULL,
      tags_read INTEGER NOT NULL DEFAULT 0,
      play_count INTEGER NOT NULL DEFAULT 0,
      last_played INTEGER,
      favorite INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_tracks_artist ON tracks(artist COLLATE NOCASE)',
  );
  await db.execute(
    'CREATE INDEX idx_tracks_album ON tracks(album COLLATE NOCASE)',
  );
  await db.execute(
    'CREATE INDEX idx_tracks_genre ON tracks(genre COLLATE NOCASE)',
  );
  await db.execute('CREATE INDEX idx_tracks_chat ON tracks(chat_id)');
  await db.execute(
    'CREATE INDEX idx_tracks_remote_unique ON tracks(remote_unique_id)',
  );
  await db.execute('''
    CREATE TABLE source_chats (
      chat_id INTEGER PRIMARY KEY,
      title TEXT NOT NULL,
      last_synced INTEGER
    )
  ''');
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('a v1 database upgrades to v2 with its rows intact', () async {
    final dir = Directory.systemTemp.createTempSync('tg_music_migration');
    final path = p.join(dir.path, 'tg_music.db');
    addTearDown(() => dir.deleteSync(recursive: true));

    final v1 = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await _createV1(db);
          await db.insert('source_chats', {'chat_id': 1, 'title': 'Chat'});
          await db.insert('tracks', {
            'id': '1_10',
            'chat_id': 1,
            'message_id': 10,
            'file_id': 100,
            'remote_unique_id': 'ru',
            'title': 'Old song',
            'artist': 'Artist',
            'album': 'Album',
            'genre': 'Rock',
            'duration_ms': 180000,
            'file_size': 1000,
            'mime_type': 'audio/mpeg',
            'file_name': 'old.mp3',
            'local_path': '/old.mp3',
            'date_added': 1000,
            'favorite': 1,
          });
        },
      ),
    );
    await v1.close();

    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    final db = repo.database;

    final tables = (await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    )).map((r) => r['name']).toSet();
    expect(
      tables,
      containsAll(<String>[
        'tracks',
        'source_chats',
        'playlists',
        'playlist_tracks',
        'lyrics',
        'track_exports',
      ]),
    );

    final columns = (await db.rawQuery('PRAGMA table_info(tracks)'))
        .map((r) => r['name'])
        .toList();
    expect(columns, contains('downloaded_at'));
    // Later versions add more columns after it (v3: hidden_at).

    final track = (await repo.trackById('1_10'))!;
    expect(track.title, 'Old song');
    expect(track.localPath, '/old.mp3');
    expect(track.favorite, isTrue);
    expect(track.downloadedAt, isNull);
    expect((await repo.sourceChats()).single.title, 'Chat');

    final fk = await db.rawQuery('PRAGMA foreign_keys');
    expect(fk.single.values.single, 1);

    // Playlist rows cascade with their playlist.
    await db.insert('playlists', {
      'id': 1,
      'name': 'P',
      'created_at': 1,
      'updated_at': 1,
    });
    await db.insert('playlist_tracks', {
      'playlist_id': 1,
      'track_id': '1_10',
      'position': 0,
      'added_at': 1,
    });
    await db.delete('playlists', where: 'id = ?', whereArgs: [1]);
    expect(await db.query('playlist_tracks'), isEmpty);
  });
}
