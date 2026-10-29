import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/diagnostics.dart';
import '../core/models/library_query.dart';
import '../core/models/library_search.dart';
import '../core/models/play_event.dart';
import '../core/models/tg_chat.dart';
import '../core/models/track.dart';
import '../core/search_text.dart';

/// Local SQLite store (sqflite) for the music library and picked source chats.
///
/// Tables:
///  - tracks: one row per [Track] (see Track.toMap for columns), PK id.
///    Indexes on artist, album, genre, chat_id, remote_unique_id.
///  - source_chats: chat_id PK, title, last_synced (ms, nullable).
///  - playlists / playlist_tracks, lyrics, track_exports: schema v2 (see
///    [_createV2Tables]); feature DAOs in their own files wrap [database].
///  - plays, search_history, lyrics.offset_ms: schema v3 (see
///    [_createV3Tables]).
///  - track_analysis: schema v4 (see [_createV4Tables]).
///  - tracks.caption: schema v5 (added in [open]'s onUpgrade).
///  - tracks.meta_edited: schema v6 (see [_addMetaEditedColumn]).
///  - tracks.source: schema v7 ('telegram' or 'device', see [_addSourceColumn]).
///    'youtube' songs are stored too (see Track.fromYtSong).
///  - tracks.cover_url: schema v8 (YouTube cover URL, see [_addCoverUrlColumn]).
///  - tracks.search_key: schema v10, the normalised text that library search
///    matches. It is computed in Dart (see [ensureSearchKeys] and
///    [SearchText]); small triggers mark a row dirty ('') when it is inserted
///    or its title, artist, album, genre or file name changes (schema v12, see
///    [_writeSearchKeyTriggers]).
///  - yt_cache: schema v13, the YouTube Music pages saved as JSON (see
///    [_createV13Tables] and YtCacheDao).
///  - tracks.in_library: schema v9. A YouTube song played without being added
///    to the library keeps a row with in_library = 0 (see [rememberPlayedYoutube]);
///    library lists leave such rows out.
///  - smart_playlists: schema v15 (see [_createV15Tables] and SmartPlaylistDao).
///
/// Device songs (source 'device') are rows only: nothing here deletes or moves
/// their file. Download, eviction, cleanup and file-id queries skip them.
/// YouTube songs' downloads are app-owned: eviction and cleanup treat them
/// like Telegram downloads, but nothing is ever sent to Telegram for them.
class LibraryRepository {
  LibraryRepository._(this._db);

  static const _schemaVersion = 15;

  /// The "chat" id of device songs. Telegram chat ids are never 0, so the
  /// chat filter can use it for "On this device". YouTube songs also carry
  /// chat id 0, so the chat filter tells them apart by source.
  static const deviceChatId = 0;

  /// The chat-filter id of YouTube songs ("YouTube Music"). Not a Telegram
  /// chat id (those are never negative), and no row has it as chat_id.
  static const youtubeChatId = -1;

  /// Telegram-only predicate for queries that must never see device songs.
  static const _telegramOnlySql = "source = 'telegram'";

  /// Predicate for queries over files the app owns: Telegram downloads and
  /// YouTube downloads, but never device songs (their files are the user's).
  static const _appOwnedSql = "source != 'device'";
  static const _dbFileName = 'tg_music.db';

  final Database _db;
  final _changes = StreamController<void>.broadcast();
  final _favoriteChanges = StreamController<void>.broadcast();

  /// False while the YouTube Music setting is off: YouTube songs are then
  /// left out of the library lists (their rows stay in the database).
  bool _youtubeVisible = true;

  /// Shows or hides YouTube songs in the library lists and groups. See
  /// [_youtubeVisible].
  void setYoutubeVisible(bool visible) => _youtubeVisible = visible;

  /// False while Telegram is turned off: Telegram songs are then left out of
  /// every list (their rows stay in the database). See [setTelegramVisible].
  bool _telegramVisible = true;

  /// Shows or hides Telegram songs in every list. Turning Telegram off hides
  /// them without deleting anything.
  void setTelegramVisible(bool visible) => _telegramVisible = visible;

  /// SQL for the Telegram rule, or '1 = 1' while Telegram is on.
  String _telegramShownSql(String alias) =>
      _telegramVisible ? '1 = 1' : "${alias}source != 'telegram'";

  /// SQL (no AND) for the library lists: a YouTube song is listed only once it
  /// is in the library, and never while YouTube Music is off. Telegram songs
  /// are left out while Telegram is off. [alias] is a table prefix such as `t.`.
  String libraryShownSql([String alias = '']) =>
      '(${_telegramShownSql(alias)} AND ${_youtubeVisible ? "NOT (${alias}source = 'youtube' AND ${alias}in_library = 0)" : "${alias}source != 'youtube'"})';

  /// SQL (no AND) for lists outside the library (Home, playlists, queue
  /// restore): YouTube songs only while YouTube Music is on. Their library
  /// membership does not matter here. [alias] is a table prefix.
  String youtubeShownSql([String alias = '']) =>
      '(${_telegramShownSql(alias)} AND ${_youtubeVisible ? '1 = 1' : "${alias}source != 'youtube'"})';

  /// SQL (no AND) for a song that plays with no network: a file on the phone
  /// (downloaded Telegram, device, downloaded YouTube), or a YouTube song whose
  /// stream is cached ([cachedYoutubeIds] are video ids). [alias] is a table
  /// prefix such as `t.`.
  String playableOfflineSql(Set<String> cachedYoutubeIds, [String alias = '']) {
    final ids = [
      for (final id in cachedYoutubeIds)
        if (_videoIdPattern.hasMatch(id)) "'yt:$id'",
    ];
    final cached = ids.isEmpty
        ? ''
        : " OR (${alias}source = 'youtube' AND ${alias}remote_unique_id IN (${ids.join(', ')}))";
    return "((${alias}local_path IS NOT NULL AND ${alias}local_path != '')$cached)";
  }

  /// YouTube video ids are letters, digits, `-` and `_`; anything else is not
  /// put into SQL.
  static final _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// SQL for the YouTube rule of the library lists, as an AND clause.
  String get _youtubeVisibilitySql => ' AND ${libraryShownSql()}';

  /// Opens (and creates/migrates) the database at the default sqflite path.
  /// Pass [path] in tests (e.g. inMemoryDatabasePath with sqflite_common_ffi).
  static Future<LibraryRepository> open({String? path}) async {
    final dbPath = path ?? p.join(await getDatabasesPath(), _dbFileName);
    final db = await openDatabase(
      dbPath,
      version: _schemaVersion,
      // Foreign keys are off by default in SQLite; playlist_tracks relies on
      // ON DELETE CASCADE.
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        await _createSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) => upgradeSchema(db, oldVersion),
    );
    final repo = LibraryRepository._(db);
    await repo.clearNonAudioLocalPaths();
    // Fills the keys left empty by an upgrade, without holding up startup.
    unawaited(
      repo.ensureSearchKeys().catchError((Object e) {
        Diagnostics.log('library', 'search keys not built: $e');
      }),
    );
    return repo;
  }

  /// Brings a database from [oldVersion] to the current schema (onUpgrade).
  /// Public so the SQL guard test can run the steps on a logging database.
  static Future<void> upgradeSchema(DatabaseExecutor db, int oldVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE tracks ADD COLUMN downloaded_at INTEGER');
      await _createV2Tables(db);
    }
    if (oldVersion < 3) await _createV3Tables(db, backfill: true);
    if (oldVersion < 4) await _createV4Tables(db);
    if (oldVersion < 5) await _addCaptionColumn(db);
    if (oldVersion < 6) await _addMetaEditedColumn(db);
    if (oldVersion < 7) await _addSourceColumn(db);
    if (oldVersion < 8) await _addCoverUrlColumn(db);
    if (oldVersion < 9) await _addInLibraryColumn(db);
    if (oldVersion < 10) await _addSearchKeyColumn(db);
    // Schema v11 had no step of its own: its SQL-built search keys could
    // not be compiled by Android's SQLite. v12 replaces them.
    if (oldVersion < 12) await _rebuildSearchKeys(db);
    if (oldVersion < 13) await _createV13Tables(db);
    if (oldVersion < 14) await _createV14Indexes(db);
    if (oldVersion < 15) await _createV15Tables(db);
  }

  /// Schema v15: smart playlists (rules are stored as JSON, see
  /// SmartPlaylist). `limit` is quoted because it is an SQL keyword.
  /// Idempotent.
  static Future<void> _createV15Tables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS smart_playlists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        rules_json TEXT NOT NULL,
        sort TEXT NOT NULL,
        "limit" INTEGER,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  /// Schema v14: indexes for the Home and list queries. Idempotent.
  /// date_added orders Recently added (its plan was a full scan plus a sort);
  /// plays(played_at, track_id) serves the time-window scans of the Home lists
  /// as a covering index. The other lists scan tracks once by design (the
  /// visibility rules touch every row), so they gain nothing from more.
  static Future<void> _createV14Indexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tracks_date_added ON tracks(date_added)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_plays_time_track '
      'ON plays(played_at, track_id)',
    );
  }

  /// Schema v13: the YouTube Music offline cache (home feed, library lists,
  /// account), one JSON document per key. Idempotent.
  static Future<void> _createV13Tables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS yt_cache (
        key TEXT PRIMARY KEY,
        json TEXT,
        updated_at INTEGER
      )
    ''');
  }

  /// One-time repair at open: an older build saved the path of an unrelated
  /// file (a profile photo, thumbnail ...) as a track's local_path when the
  /// stored TDLib file id pointed at another file. Clears those paths so the
  /// tracks download again. Returns how many rows were cleared.
  Future<int> clearNonAudioLocalPaths() async {
    final n = await _db.rawUpdate(
      'UPDATE tracks SET local_path = NULL, downloaded_at = NULL '
      "WHERE source = 'telegram' AND local_path IS NOT NULL AND local_path != '' AND ("
      "LOWER(local_path) LIKE '%.jpg' OR LOWER(local_path) LIKE '%.jpeg' "
      "OR LOWER(local_path) LIKE '%.png' OR LOWER(local_path) LIKE '%.webp' "
      "OR LOWER(local_path) LIKE '%.gif' "
      "OR LOWER(local_path) LIKE '%/profile_photos/%' "
      "OR LOWER(local_path) LIKE '%/thumbnails/%' "
      "OR LOWER(local_path) LIKE '%/photos/%' "
      "OR LOWER(local_path) LIKE '%/stickers/%')",
    );
    if (n > 0) {
      Diagnostics.log('library', 'cleared $n non-audio local path(s)');
    }
    return n;
  }

  /// Stores a fresh TDLib file id for a track (resolved with GetMessage).
  Future<void> updateFileId(String id, int fileId) async {
    await _db.update(
      'tracks',
      {'file_id': fileId},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Puts a YouTube song in the library: its row is created if needed, or an
  /// unlisted row (see [rememberPlayedYoutube]) becomes a library song.
  Future<void> addYoutubeToLibrary(Track track) async {
    await upsertTracks([track]);
    await _db.update(
      'tracks',
      {'in_library': 1},
      where: "id = ? AND source = 'youtube'",
      whereArgs: [track.id],
    );
    _notify();
  }

  /// Keeps a YouTube song that was played but not added to the library, so
  /// its plays, stats, Last.fm scrobbles and the queue can find it. An
  /// existing row is left as it is. Library lists never show these rows.
  Future<void> rememberPlayedYoutube(Track track) async {
    await _db.insert('tracks', {
      ...track.toMap(),
      'in_library': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Records a finished YouTube download: its local file, the real size (so
  /// storage totals count it) and the download time for LRU eviction. The
  /// row is created first if needed (see [upsertTracks]).
  Future<void> markYoutubeDownloaded(
    String id, {
    required String localPath,
    required int fileSize,
  }) async {
    await _db.update(
      'tracks',
      {
        'local_path': localPath,
        'file_size': fileSize,
        'downloaded_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: "id = ? AND source = 'youtube'",
      whereArgs: [id],
    );
    _notify();
  }

  /// Creates the whole current schema (onCreate). Public for the SQL guard
  /// test, see [upgradeSchema].
  static Future<void> createSchema(DatabaseExecutor db) => _createSchema(db);

  static Future<void> _createSchema(DatabaseExecutor db) async {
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
        favorite INTEGER NOT NULL DEFAULT 0,
        downloaded_at INTEGER,
        hidden_at INTEGER,
        favorited_at INTEGER,
        caption TEXT,
        meta_edited INTEGER NOT NULL DEFAULT 0,
        source TEXT NOT NULL DEFAULT 'telegram',
        cover_url TEXT,
        in_library INTEGER NOT NULL DEFAULT 1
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
    await _createV2Tables(db);
    await _createV3Tables(db);
    await _createV4Tables(db);
    await _addSearchKeyColumn(db);
    await _writeSearchKeyTriggers(db);
    await _createV13Tables(db);
    await _createV14Indexes(db);
    await _createV15Tables(db);
  }

  /// Schema v3: listening history, search history and per-track lyrics
  /// offsets. Idempotent. With [backfill] (upgrades only) the history gets one
  /// row per track that has a last_played, so Recently played works at once.
  static Future<void> _createV3Tables(
    DatabaseExecutor db, {
    bool backfill = false,
  }) async {
    final existed = await _tableExists(db, 'plays');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS plays (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        track_id TEXT NOT NULL,
        played_at INTEGER NOT NULL,
        listened_ms INTEGER NOT NULL,
        completed INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_plays_track ON plays(track_id, played_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_plays_time ON plays(played_at)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS search_history (
        query TEXT PRIMARY KEY,
        used_at INTEGER NOT NULL
      )
    ''');
    final trackColumns = await db.rawQuery('PRAGMA table_info(tracks)');
    if (!trackColumns.any((c) => c['name'] == 'hidden_at')) {
      // Recycle bin: null = visible, otherwise the moment it was hidden.
      await db.execute('ALTER TABLE tracks ADD COLUMN hidden_at INTEGER');
    }
    if (!trackColumns.any((c) => c['name'] == 'favorited_at')) {
      // When the song was liked; orders Liked songs (newest first).
      await db.execute('ALTER TABLE tracks ADD COLUMN favorited_at INTEGER');
    }
    // Favorites that predate the column: the last play, or now when there is
    // none. Only rows still without a time are touched, so this is idempotent.
    await db.rawUpdate(
      'UPDATE tracks SET favorited_at = COALESCE(last_played, ?) '
      'WHERE favorite = 1 AND favorited_at IS NULL',
      [DateTime.now().millisecondsSinceEpoch],
    );
    final lyricsColumns = await db.rawQuery('PRAGMA table_info(lyrics)');
    final hasOffset = lyricsColumns.any((c) => c['name'] == 'offset_ms');
    if (!hasOffset) {
      await db.execute(
        'ALTER TABLE lyrics ADD COLUMN offset_ms INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (backfill && !existed) {
      await db.execute('''
        INSERT INTO plays(track_id, played_at, listened_ms, completed)
        SELECT id, last_played, 0, 0 FROM tracks WHERE last_played IS NOT NULL
      ''');
    }
  }

  /// Schema v5: song text posted with the message; null = not fetched yet.
  /// Idempotent, so a database that already has the column is left alone.
  static Future<void> _addCaptionColumn(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(tracks)');
    if (!cols.any((c) => c['name'] == 'caption')) {
      await db.execute('ALTER TABLE tracks ADD COLUMN caption TEXT');
    }
  }

  /// Schema v6: 0 = untouched, 1 = edited by the user, 2 = fixed from an online
  /// match. Idempotent.
  static Future<void> _addMetaEditedColumn(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(tracks)');
    if (!cols.any((c) => c['name'] == 'meta_edited')) {
      await db.execute(
        'ALTER TABLE tracks ADD COLUMN meta_edited INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  /// Schema v7: where the song comes from. Existing rows are Telegram songs.
  /// Idempotent.
  static Future<void> _addSourceColumn(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(tracks)');
    if (!cols.any((c) => c['name'] == 'source')) {
      await db.execute(
        "ALTER TABLE tracks ADD COLUMN source TEXT NOT NULL DEFAULT 'telegram'",
      );
    }
  }

  /// Schema v8: the YouTube cover URL. Idempotent.
  static Future<void> _addCoverUrlColumn(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(tracks)');
    if (!cols.any((c) => c['name'] == 'cover_url')) {
      await db.execute('ALTER TABLE tracks ADD COLUMN cover_url TEXT');
    }
  }

  /// Schema v9: YouTube songs that are only known from playback (see
  /// [rememberPlayedYoutube]). Existing rows count as library songs.
  static Future<void> _addInLibraryColumn(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(tracks)');
    if (!cols.any((c) => c['name'] == 'in_library')) {
      await db.execute(
        'ALTER TABLE tracks ADD COLUMN in_library INTEGER NOT NULL DEFAULT 1',
      );
    }
  }

  /// Schema v10: `tracks.search_key`, the text library search matches. Only
  /// the column is added here; the keys are computed in Dart by
  /// [ensureSearchKeys]. Idempotent.
  static Future<void> _addSearchKeyColumn(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(tracks)');
    if (!cols.any((c) => c['name'] == 'search_key')) {
      await db.execute(
        "ALTER TABLE tracks ADD COLUMN search_key TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  /// Schema v12: the search keys are rebuilt. Replaces the SQL-built keys and
  /// triggers of v10 and v11, which Android's SQLite parser rejects (its
  /// stack is too small for the nested REPLACE calls). Every key is marked
  /// dirty, and [ensureSearchKeys] rebuilds them.
  static Future<void> _rebuildSearchKeys(DatabaseExecutor db) async {
    await _writeSearchKeyTriggers(db);
    await db.execute("UPDATE tracks SET search_key = '$_dirtySearchKey'");
  }

  /// Creates the search key triggers. They hold no text logic: they only mark
  /// the row dirty, and Dart computes the key later. Old trigger names are
  /// dropped first. Idempotent.
  static Future<void> _writeSearchKeyTriggers(DatabaseExecutor db) async {
    for (final name in [
      ..._legacySearchKeyTriggers,
      _searchKeyInsertTrigger,
      _searchKeyUpdateTrigger,
    ]) {
      await db.execute('DROP TRIGGER IF EXISTS $name');
    }
    await db.execute('''
      CREATE TRIGGER $_searchKeyInsertTrigger AFTER INSERT ON tracks
      BEGIN
        UPDATE tracks SET search_key = '$_dirtySearchKey' WHERE id = NEW.id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER $_searchKeyUpdateTrigger
      AFTER UPDATE OF ${_searchFields.join(', ')} ON tracks
      BEGIN
        UPDATE tracks SET search_key = '$_dirtySearchKey' WHERE id = NEW.id;
      END
    ''');
  }

  /// Triggers written by schema v10 and v11, which are dropped by v12.
  static const _legacySearchKeyTriggers = [
    'tracks_search_key_insert',
    'tracks_search_key_update',
  ];
  static const _searchKeyInsertTrigger = 'tracks_search_dirty_insert';
  static const _searchKeyUpdateTrigger = 'tracks_search_dirty_update';

  /// The search_key of a row that must be computed. The column is NOT NULL,
  /// so the marker is an empty string. A real key is never empty: it has
  /// newlines between its fields.
  static const _dirtySearchKey = '';

  /// Rows computed per transaction by [ensureSearchKeys]. Small, so a read
  /// queued behind it waits a few milliseconds at most.
  static const _searchKeyBatch = 300;

  /// Each pass starts after the previous one, so passes never overlap.
  Future<void> _searchKeyQueue = Future<void>.value();

  /// Computes the search key of every row marked dirty, in batches of
  /// [_searchKeyBatch], yielding to the event loop between batches. Cheap when
  /// nothing is dirty. Nothing waits for it: search and the lists match rows
  /// that are still dirty on their raw text (see [_termClause]).
  Future<void> ensureSearchKeys() {
    final run = _searchKeyQueue.then((_) => _computeDirtySearchKeys());
    _searchKeyQueue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<void> _computeDirtySearchKeys() async {
    final sw = Stopwatch()..start();
    var total = 0;
    Set<Object?> previous = const {};
    while (true) {
      final rows = await _db.rawQuery(
        'SELECT id, ${_searchFields.join(', ')} FROM tracks '
        'WHERE search_key = ? LIMIT ?',
        [_dirtySearchKey, _searchKeyBatch],
      );
      if (rows.isEmpty) {
        if (total > 0) {
          Diagnostics.log(
            'db',
            'search keys: $total row(s) in ${sw.elapsedMilliseconds} ms',
          );
        }
        return;
      }
      // Safety net: the same rows still dirty after a write means the key
      // did not stick. Stop instead of spinning on them forever.
      final ids = {for (final r in rows) r['id']};
      if (ids.length == previous.length && ids.containsAll(previous)) {
        Diagnostics.log(
          'library',
          'search keys: ${ids.length} row(s) stayed dirty, stopping',
        );
        return;
      }
      previous = ids;
      await _db.transaction((txn) async {
        final batch = txn.batch();
        for (final r in rows) {
          batch.update(
            'tracks',
            {'search_key': _searchKeyOf(r)},
            where: 'id = ?',
            whereArgs: [r['id']],
          );
        }
        await batch.commit(noResult: true);
      });
      total += rows.length;
      // Let queued reads (Home, search, the queue) run between batches.
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// The search key of a song row: the normalised title, artist, album,
  /// genre and base file name (see [SearchText.fileBase]), one per line.
  static String _searchKeyOf(Map<String, Object?> row) => SearchText.normalize(
    [
      for (final f in _searchFields)
        f == 'file_name'
            ? SearchText.fileBase(row[f] as String)
            : row[f] as String,
    ].join('\n'),
  );

  /// The columns the search key is built from.
  static const _searchFields = [
    'title',
    'artist',
    'album',
    'genre',
    'file_name',
  ];

  /// True when [text] contains every term (terms are already normalised).
  static bool _matchesAllTerms(String text, List<String> terms) {
    final normalized = SearchText.normalize(text);
    return terms.every((t) => normalized.contains(t));
  }

  /// Schema v4: cached AutoMix analysis (see TrackAnalysisDao). Idempotent.
  static Future<void> _createV4Tables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS track_analysis (
        track_id TEXT PRIMARY KEY,
        json TEXT NOT NULL,
        analyzed_at INTEGER NOT NULL,
        version INTEGER NOT NULL
      )
    ''');
  }

  static Future<bool> _tableExists(DatabaseExecutor db, String name) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [name],
    );
    return rows.isNotEmpty;
  }

  /// Schema v2 tables. Uses IF NOT EXISTS so a partly applied upgrade can be
  /// run again safely.
  static Future<void> _createV2Tables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_tracks (
        playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
        track_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        added_at INTEGER NOT NULL,
        PRIMARY KEY (playlist_id, track_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_tracks_order '
      'ON playlist_tracks(playlist_id, position)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS lyrics (
        track_id TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        synced_lrc TEXT,
        plain TEXT,
        instrumental INTEGER NOT NULL DEFAULT 0,
        fetched_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS track_exports (
        track_id TEXT PRIMARY KEY,
        uri TEXT NOT NULL,
        relative_path TEXT NOT NULL,
        exported_at INTEGER NOT NULL
      )
    ''');
  }

  /// The underlying database, for feature DAOs (playlists, lyrics, exports).
  Database get database => _db;

  /// Emits whenever tracks or source chats change, so UI lists can refresh.
  Stream<void> get changes => _changes.stream;

  /// Fires after [setFavorite] changed a like. Narrow on purpose: a like does
  /// not touch [changes], so sync, cover, stats, home and storage listeners
  /// stay idle; only views that show the heart or the Liked songs list listen.
  Stream<void> get favoriteChanges => _favoriteChanges.stream;

  void _notify() {
    _changeSeq++;
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Counts every [changes] event. A coalesced read is only shared while no
  /// write happened since it started (see [coalesced]).
  int _changeSeq = 0;

  /// Reads in flight, by key (see [coalesced]).
  final Map<String, Future<Object?>> _inFlight = {};

  /// Runs [run] unless an identical read is already in flight with no write
  /// since: then that read's future is shared. Stops a burst of invalidations
  /// (Home's five lists, several times over) from running the same query
  /// several times at once; sqflite runs them one by one anyway.
  Future<T> coalesced<T>(String key, Future<T> Function() run) {
    final k = '$_changeSeq|$_youtubeVisible|$_telegramVisible|$key';
    final running = _inFlight[k];
    if (running != null) return running as Future<T>;
    final future = run();
    _inFlight[k] = future;
    future.whenComplete(() {
      if (identical(_inFlight[k], future)) _inFlight.remove(k);
    }).ignore();
    return future;
  }

  /// Lets a feature DAO that wrote through [database] refresh the lists.
  void notifyChanged() => _notify();

  /// A read longer than this is noted in the Diagnostics log (see [timedRead]).
  static const slowQueryWarning = Duration(seconds: 3);

  /// Runs a read and notes it under the 'db' tag when it is slow: once it has
  /// run [slowQueryWarning] (it may still never finish), and again with its
  /// total time when it does finish. Logs the [what] name only, never rows.
  Future<T> timedRead<T>(String what, Future<T> Function() run) async {
    final sw = Stopwatch()..start();
    var warned = false;
    // On the root zone's clock: the threshold is device time, and a fake
    // clock in tests must not keep this watchdog pending.
    final timer = Zone.root.createTimer(slowQueryWarning, () {
      warned = true;
      Diagnostics.log(
        'db',
        '$what still running after ${slowQueryWarning.inSeconds} s',
      );
    });
    try {
      return await run();
    } finally {
      timer.cancel();
      if (warned) {
        Diagnostics.log(
          'db',
          '$what finished after ${sw.elapsedMilliseconds} ms',
        );
      }
    }
  }

  // ---- tracks ----

  /// Inserts new tracks; for existing ids keeps local_path, cover_path,
  /// tags_read, play_count, last_played, favorite and any tag-derived fields
  /// when tags_read is already 1. Returns number of newly inserted rows.
  ///
  /// Rows whose stored values would not change are not written at all.
  /// [notify] false leaves the [changes] event to the caller (a batch sync
  /// emits one event at its end). Returns the number of inserted rows.
  Future<int> upsertTracks(List<Track> tracks, {bool notify = true}) async {
    if (tracks.isEmpty) return 0;
    var inserted = 0;
    var changed = 0;
    await _db.transaction((txn) async {
      // Load the existing rows for these ids (in chunks, to stay under the
      // SQLite variable limit).
      final existing = <String, Map<String, Object?>>{};
      final ids = tracks.map((t) => t.id).toSet().toList();
      for (var i = 0; i < ids.length; i += 500) {
        final chunk = ids.sublist(i, (i + 500).clamp(0, ids.length));
        final rows = await txn.query(
          'tracks',
          where: 'id IN (${_placeholders(chunk.length)})',
          whereArgs: chunk,
        );
        for (final r in rows) {
          existing[r['id'] as String] = r;
        }
      }

      final batch = txn.batch();
      for (final track in tracks) {
        final values = track.toMap();
        final old = existing[track.id];
        if (old == null) {
          batch.insert('tracks', values);
          existing[track.id] = values; // a duplicate later in the list updates
          inserted++;
          continue;
        }
        // Fields that belong to the local copy or the user, never overwritten.
        for (final key in const [
          'local_path',
          'cover_path',
          'tags_read',
          'play_count',
          'last_played',
          'favorite',
          'downloaded_at',
          'hidden_at',
          'favorited_at',
          'meta_edited',
        ]) {
          values[key] = old[key];
        }
        // A YouTube song's size is learned from its download, not the row.
        if (old['source'] == 'youtube') {
          values['file_size'] = old['file_size'];
          if (values['cover_url'] == null) {
            values['cover_url'] = old['cover_url'];
          }
        }
        // Tag-derived fields survive a re-sync once the tags were read.
        // A sync that finds no caption (null) keeps the one already stored.
        if (values['caption'] == null && old['caption'] != null) {
          values['caption'] = old['caption'];
        }
        if ((old['tags_read'] as int? ?? 0) == 1 ||
            (old['meta_edited'] as int? ?? 0) > 0) {
          for (final key in const [
            'title',
            'artist',
            'album',
            'genre',
            'year',
            'track_number',
          ]) {
            values[key] = old[key];
          }
        }
        existing[track.id] = values;
        if (!_rowChanged(values, old)) continue;
        changed++;
        batch.update('tracks', values, where: 'id = ?', whereArgs: [track.id]);
      }
      await batch.commit(noResult: true);
    });
    lastUpsertChanged = inserted + changed;
    if (notify && (inserted > 0 || changed > 0)) _notify();
    return inserted;
  }

  /// Rows the last [upsertTracks] call wrote (inserts and real updates).
  int lastUpsertChanged = 0;

  /// True when [values] would change the stored row [old] in any column.
  static bool _rowChanged(Map<String, Object?> values, Map<String, Object?> old) {
    for (final e in values.entries) {
      final a = e.value;
      final b = old[e.key];
      if (a == null || b == null) {
        if (a != b) return true;
        continue;
      }
      // Stored values come back with the same Dart types, so their text
      // is a faithful comparison (ints, strings, 0/1 flags).
      if (a.toString() != b.toString()) return true;
    }
    return false;
  }

  /// Stores the caption fetched for a track. '' means checked, no text.
  Future<void> setCaption(String trackId, String caption) async {
    await _db.update(
      'tracks',
      {'caption': caption},
      where: 'id = ?',
      whereArgs: [trackId],
    );
    _notify();
  }

  Future<void> updateTrack(Track track) async {
    final values = track.toMap()..remove('id');
    await _db.update('tracks', values, where: 'id = ?', whereArgs: [track.id]);
    _notify();
  }

  /// Writes only download/tag results; never touches favorite, play_count,
  /// last_played or the sync-owned columns. Returns the fresh row.
  Future<Track?> saveDownloadResult(
    String id, {
    required int fileId,
    required String localPath,
    String? coverPath,
    bool? tagsRead,
    String? title,
    String? artist,
    String? album,
    String? genre,
    int? year,
    int? trackNumber,
  }) async {
    final values = <String, Object?>{
      'file_id': fileId,
      'local_path': localPath,
      'cover_path': ?coverPath,
      if (tagsRead != null) 'tags_read': tagsRead ? 1 : 0,
      'title': ?title,
      'artist': ?artist,
      'album': ?album,
      'genre': ?genre,
      'year': ?year,
      'track_number': ?trackNumber,
    };
    await _db.transaction((txn) async {
      // Songs the user (or an online match) fixed keep their text fields, and
      // a custom cover is never replaced by the one inside the file.
      final cur = await txn.query(
        'tracks',
        columns: ['meta_edited', 'cover_path'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (cur.isNotEmpty) {
        if ((cur.first['meta_edited'] as int? ?? 0) > 0) {
          for (final key in const [
            'title',
            'artist',
            'album',
            'genre',
            'year',
            'track_number',
          ]) {
            values.remove(key);
          }
        }
        if (isCustomCoverPath(cur.first['cover_path'] as String?)) {
          values.remove('cover_path');
        }
      }
      await txn.update('tracks', values, where: 'id = ?', whereArgs: [id]);
      // Stamped once, the first time a local file exists.
      await txn.rawUpdate(
        'UPDATE tracks SET downloaded_at = COALESCE(downloaded_at, ?) WHERE id = ?',
        [DateTime.now().millisecondsSinceEpoch, id],
      );
    });
    _notify();
    return trackById(id);
  }

  /// Folder name (inside the covers folder) of covers chosen by the user or an
  /// online match. Kept apart so tag reading never deletes or replaces them.
  static const customCoverDir = 'custom';

  static bool isCustomCoverPath(String? path) =>
      path != null && p.basename(p.dirname(path)) == customCoverDir;

  /// Stores corrected metadata. Writes the database only, never the audio
  /// file. Applies to every copy of the song (same Telegram unique id) so the
  /// de-duplicated lists agree. [coverPath] null leaves the cover alone.
  /// [source]: 1 = user, 2 = online match. Artist/album/genre pages are
  /// queried live from these columns, so they follow at once.
  Future<void> saveMetaEdit(
    String id, {
    required String title,
    required String artist,
    required String album,
    required String genre,
    int? year,
    int? trackNumber,
    String? coverPath,
    int source = 1,
  }) async {
    final values = <String, Object?>{
      'title': title,
      'artist': artist,
      'album': album,
      'genre': genre,
      'year': year,
      'track_number': trackNumber,
      'meta_edited': source,
      'cover_path': ?coverPath,
    };
    await _db.update(
      'tracks',
      values,
      where:
          "id = ? OR (remote_unique_id != '' AND remote_unique_id = "
          '(SELECT remote_unique_id FROM tracks WHERE id = ?))',
      whereArgs: [id, id],
    );
    _notify();
  }

  Future<Track?> trackById(String id) async {
    final rows = await _db.query(
      'tracks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Track.fromMap(rows.first);
  }

  /// Sorted + filtered tracks, one row per song (see [_uniqueSongsSql]).
  /// Sorting is case-insensitive; ties broken by artist, album, track_number,
  /// title.
  Future<List<Track>> tracks(LibraryQuery query) async {
    // Hidden tracks (recycle bin) never reach lists, groups or counts.
    final where = <String>['hidden_at IS NULL'];
    final args = <Object?>[];

    // Every term must match the normalised search key (see [SearchText]).
    final terms = SearchText.terms(query.search ?? '');
    if (terms.isNotEmpty) {
      final (clause, clauseArgs) = _searchClause(
        terms,
        await _dirtyMatches(terms),
      );
      where.add(clause);
      args.addAll(clauseArgs);
    }
    if (query.artist != null) {
      where.add('artist = ? COLLATE NOCASE');
      args.add(query.artist);
    }
    if (query.album != null) {
      where.add('album = ? COLLATE NOCASE');
      args.add(query.album);
    }
    if (query.genre != null) {
      where.add('genre = ? COLLATE NOCASE');
      args.add(query.genre);
    }
    if (query.year != null) {
      where.add('year = ?');
      args.add(query.year);
    }
    // Union of the set and the single-chat field; empty means no chat filter.
    final chats = <int>{
      ...query.chatIds,
      if (query.chatId != null) query.chatId!,
    };
    if (chats.isNotEmpty) {
      // Chat id 0 is "On this device": device songs only. YouTube songs also
      // carry chat id 0 and must not match it.
      final sorted =
          chats.where((c) => c != deviceChatId && c != youtubeChatId).toList()
            ..sort();
      final parts = <String>[
        if (sorted.isNotEmpty)
          'chat_id IN (${List.filled(sorted.length, '?').join(', ')})',
        if (chats.contains(deviceChatId)) "source = 'device'",
        if (chats.contains(youtubeChatId)) "source = 'youtube'",
      ];
      where.add('(${parts.join(' OR ')})');
      args.addAll(sorted);
    }
    if (query.favoritesOnly) {
      where.add('favorite = 1');
    }
    if (query.downloadedOnly) {
      where.add(playableOfflineSql(query.cachedYoutubeIds));
    }

    // [missing] is a first sort key that puts unknown values (no year, zero
    // duration) last in both directions.
    final (String? missing, String column) = switch (query.sort) {
      TrackSort.title => (null, 'title COLLATE NOCASE'),
      TrackSort.artist => (null, 'artist COLLATE NOCASE'),
      TrackSort.album => (null, 'album COLLATE NOCASE'),
      TrackSort.genre => (null, 'genre COLLATE NOCASE'),
      TrackSort.year => ('year IS NULL', 'year'),
      TrackSort.duration => ('duration_ms = 0', 'duration_ms'),
      TrackSort.dateAdded => (null, 'date_added'),
      TrackSort.playCount => (null, 'play_count'),
    };
    final dir = query.descending ? 'DESC' : 'ASC';
    final orderBy = [
      ?missing,
      '$column $dir',
      'artist COLLATE NOCASE',
      'album COLLATE NOCASE',
      'track_number IS NULL',
      'track_number',
      'title COLLATE NOCASE',
      'id',
    ].join(', ');

    where.add(libraryShownSql());
    final rows = await _db.rawQuery(
      'SELECT * FROM (${_uniqueSongsSql(where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}')}) '
      'ORDER BY $orderBy',
      args,
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Groups for Artists / Albums / Genres / Years / Chats views, sorted by
  /// label (case-insensitive). [search] filters group labels.
  ///
  /// Artist, album and genre groups count one row per song (see
  /// [_uniqueSongsSql]), so their counts match the songs listed for the group.
  /// Year and chat groups count raw rows.
  Future<List<LibraryGroup>> groups(GroupField field, {String? search}) =>
      timedRead(
        'groups.${field.name}',
        () => _groups(field, search: search),
      );

  Future<List<LibraryGroup>> _groups(GroupField field, {String? search}) async {
    // Artist, album and genre groups are case-insensitive, matching the
    // NOCASE filters used by [tracks]; the label is the smallest spelling.
    final String labelExpr;
    final String groupBy;
    final String from;
    final String extraWhere;
    var subtitleExpr = 'NULL';
    var withClause = '';
    switch (field) {
      case GroupField.artist:
        labelExpr = 'MIN(artist)';
        groupBy = 'artist COLLATE NOCASE';
        from = 'uniq';
        extraWhere = '';
      case GroupField.album:
        labelExpr = 'MIN(album)';
        groupBy = 'album COLLATE NOCASE';
        from = 'uniq';
        extraWhere = '';
        // The album's most common artist, computed for every album in one
        // grouped pass (see [albumArtists]) instead of a subquery per album.
        subtitleExpr = 'MIN(lower(album))';
      case GroupField.genre:
        labelExpr = 'MIN(genre)';
        groupBy = 'genre COLLATE NOCASE';
        from = 'uniq';
        extraWhere = '';
      case GroupField.year:
        labelExpr = 'CAST(year AS TEXT)';
        groupBy = 'year';
        from = 'tracks';
        extraWhere =
            'WHERE year IS NOT NULL AND hidden_at IS NULL AND ${libraryShownSql()}';
      case GroupField.chat:
        labelExpr = 'COALESCE(c.title, CAST(t.chat_id AS TEXT))';
        groupBy = 't.chat_id';
        from = 'tracks t LEFT JOIN source_chats c ON c.chat_id = t.chat_id';
        extraWhere = 'WHERE t.hidden_at IS NULL AND t.source = \'telegram\'';
    }
    if (from == 'uniq') {
      withClause =
          'WITH uniq AS (${_uniqueSongsSql('WHERE hidden_at IS NULL$_youtubeVisibilitySql')}) ';
    }
    final chat = field == GroupField.chat;
    final keyExpr = chat ? 'CAST(t.chat_id AS TEXT)' : labelExpr;
    final col = chat ? 't.' : '';

    // Years read newest first; text labels sort case-insensitively.
    final order = field == GroupField.year
        ? 'year DESC'
        : 'label COLLATE NOCASE';
    final rows = await _db.rawQuery('''
      $withClause
      SELECT $keyExpr AS grp_key,
             $labelExpr AS label,
             $subtitleExpr AS subtitle,
             COUNT(*) AS track_count,
             SUM(${col}duration_ms) AS total_ms,
             MIN(${col}cover_path) AS cover_path
      FROM $from
      $extraWhere
      GROUP BY $groupBy
      ORDER BY $order
    ''');

    final artistOf = field == GroupField.album
        ? await _albumArtists()
        : const <String, String>{};

    // Every term must match the normalised label (see [SearchText]). Done in
    // Dart: the labels are few, and SQL cannot normalise them cheaply.
    final terms = SearchText.terms(search ?? '');
    return [
      for (final r in rows)
        if (_matchesAllTerms(r['label'] as String, terms))
          LibraryGroup(
            field: field,
            key: r['grp_key'] as String,
            label: r['label'] as String,
            subtitle: field == GroupField.album
                ? artistOf[r['subtitle'] as String?]
                : r['subtitle'] as String?,
            trackCount: r['track_count'] as int,
            totalDuration: Duration(
              milliseconds: (r['total_ms'] as num?)?.toInt() ?? 0,
            ),
            coverPath: r['cover_path'] as String?,
          ),
    ];
  }

  /// Album (lower-cased, NOCASE rule) -> its most common artist, ties by the
  /// artist name. One grouped query over the unique songs.
  Future<Map<String, String>> _albumArtists() async {
    final rows = await _db.rawQuery('''
      WITH uniq AS (${_uniqueSongsSql('WHERE hidden_at IS NULL$_youtubeVisibilitySql')})
      SELECT lower(album) AS album_key, artist, COUNT(*) AS n
      FROM uniq
      GROUP BY lower(album), artist
      ORDER BY album_key, n DESC, artist COLLATE NOCASE
    ''');
    final out = <String, String>{};
    for (final r in rows) {
      final key = r['album_key'] as String;
      out.putIfAbsent(key, () => r['artist'] as String);
    }
    return out;
  }

  // ---- search ----

  /// Rows whose key is still dirty are matched in Dart with the same rules as
  /// the keys (see [_dirtyMatches]), so a search never waits for
  /// [ensureSearchKeys]. Past this many dirty rows (a first start after an
  /// upgrade) the rows fall back to the raw-text clause [_termClause].
  static const _maxDirtyMatched = 900;

  /// The search clause for [terms] (non-empty) and the arguments it needs.
  /// [dirtyIds] are the dirty rows that match in Dart; null when there are too
  /// many dirty rows to match that way.
  (String, List<Object?>) _searchClause(
    List<String> terms,
    List<String>? dirtyIds,
  ) {
    if (dirtyIds == null) {
      return (
        [for (final _ in terms) _termClause].join(' AND '),
        [
          for (final t in terms) ...[
            '%${_escapeLike(t)}%',
            '%${_escapeLike(t)}%',
          ],
        ],
      );
    }
    final keyed = [for (final _ in terms) _keyLike].join(' AND ');
    final dirty = dirtyIds.isEmpty
        ? ''
        : ' OR (search_key = \'\' AND id IN (${_placeholders(dirtyIds.length)}))';
    return (
      "((search_key != '' AND $keyed)$dirty)",
      [
        for (final t in terms) '%${_escapeLike(t)}%',
        ...dirtyIds,
      ],
    );
  }

  static const _keyLike = "search_key LIKE ? ESCAPE '\\'";

  /// Ids of the dirty rows (search_key '') that match [terms] once their text
  /// is normalised. Null when there are more dirty rows than
  /// [_maxDirtyMatched]. Dirty rows are few outside a first start after an
  /// upgrade, so this is one small read.
  Future<List<String>?> _dirtyMatches(List<String> terms) async {
    final rows = await _db.rawQuery(
      'SELECT id, ${_searchFields.join(', ')} FROM tracks '
      "WHERE search_key = '' LIMIT ?",
      [_maxDirtyMatched + 1],
    );
    if (rows.length > _maxDirtyMatched) return null;
    return [
      for (final r in rows)
        if (_matchesAllTerms(_searchKeyOf(r), terms)) r['id'] as String,
    ];
  }

  /// One search term, as a SQL clause with two arguments (the same pattern
  /// twice), used only when there are too many dirty rows to match in Dart
  /// (see [_searchClause]). Raw text, so only approximately normalised.
  static const _termClause =
      "((search_key != '' AND search_key LIKE ? ESCAPE '\\') OR "
      "(search_key = '' AND (title || char(10) || artist || char(10) || "
      "album || char(10) || genre || char(10) || file_name) "
      "LIKE ? ESCAPE '\\'))";

  /// Local library search. It never touches the network, so it works offline.
  ///
  /// Songs match on title, artist, album, genre and file name; artists, albums
  /// and genres on their names (see [groups]); playlists on their names. Every
  /// term of [query] must match, case-insensitively and ignoring diacritics
  /// and Persian/Arabic spelling variants (see [SearchText]).
  ///
  /// Hidden rows, YouTube songs outside the library, and songs of a turned-off
  /// source never match (see [libraryShownSql]). [sections] limits the work to
  /// what a view shows (all sections when null). [limit] caps the song rows;
  /// [LibrarySearchResults.songTotal] still counts every matching song. Groups
  /// and playlists come back whole (there are few of them), so a view can
  /// show a preview and still know the total.
  Future<LibrarySearchResults> search(
    String query, {
    Set<LibrarySection>? sections,
    int? limit,
  }) => timedRead(
    'search',
    () => _search(query, sections: sections, limit: limit),
  );

  Future<LibrarySearchResults> _search(
    String query, {
    Set<LibrarySection>? sections,
    int? limit,
  }) async {
    final terms = SearchText.terms(query);
    if (terms.isEmpty) return LibrarySearchResults.empty;
    final wanted = sections ?? LibrarySection.values.toSet();
    final cap = limit ?? -1;

    var songs = <Track>[];
    var songTotal = 0;
    if (wanted.contains(LibrarySection.songs)) {
      final (clause, clauseArgs) = _searchClause(
        terms,
        await _dirtyMatches(terms),
      );
      final from = _uniqueSongsSql(
        'WHERE hidden_at IS NULL AND ${libraryShownSql()} AND $clause',
      );
      final args = clauseArgs;
      final rows = await _db.rawQuery(
        'SELECT * FROM ($from) '
        'ORDER BY title COLLATE NOCASE, artist COLLATE NOCASE, id '
        'LIMIT ?',
        [...args, cap],
      );
      songs = rows.map(Track.fromMap).toList();
      if (limit == null) {
        songTotal = songs.length;
      } else {
        final count = await _db.rawQuery(
          'SELECT COUNT(*) AS n FROM ($from)',
          args,
        );
        songTotal = (count.first['n'] as int?) ?? 0;
      }
    }

    final artists = wanted.contains(LibrarySection.artists)
        ? await groups(GroupField.artist, search: query)
        : const <LibraryGroup>[];
    final albums = wanted.contains(LibrarySection.albums)
        ? await groups(GroupField.album, search: query)
        : const <LibraryGroup>[];
    final genres = wanted.contains(LibrarySection.genres)
        ? await groups(GroupField.genre, search: query)
        : const <LibraryGroup>[];

    var playlists = <PlaylistHit>[];
    if (wanted.contains(LibrarySection.playlists)) {
      final rows = await _db.rawQuery('''
        SELECT p.id, p.name,
          (SELECT COUNT(*) FROM playlist_tracks pt
             JOIN tracks t ON t.id = pt.track_id
            WHERE pt.playlist_id = p.id AND t.hidden_at IS NULL
              AND ${youtubeShownSql('t.')}) AS track_count
        FROM playlists p
        ORDER BY p.updated_at DESC, p.id DESC
        ''');
      // Names are matched in Dart, after normalisation (see [SearchText]).
      playlists = [
        for (final r in rows)
          if (_matchesAllTerms(r['name'] as String, terms))
            PlaylistHit(
              id: r['id'] as int,
              name: r['name'] as String,
              trackCount: (r['track_count'] as int?) ?? 0,
            ),
      ];
    }

    return LibrarySearchResults(
      songs: songs,
      songTotal: songTotal,
      artists: artists,
      albums: albums,
      genres: genres,
      playlists: playlists,
    );
  }

  Future<void> markPlayed(String trackId) async {
    await _db.rawUpdate(
      'UPDATE tracks SET play_count = play_count + 1, last_played = ? WHERE id = ?',
      [DateTime.now().millisecondsSinceEpoch, trackId],
    );
    _notify();
  }

  /// Records a qualified play and bumps tracks.play_count / last_played in one
  /// transaction. Returns the plays.id. Notifies.
  Future<int> recordPlay(PlayEvent e) async {
    final playId = await _db.transaction<int>((txn) async {
      final ms = e.playedAt.millisecondsSinceEpoch;
      final id = await txn.insert('plays', {
        'track_id': e.trackId,
        'played_at': ms,
        'listened_ms': e.listenedMs,
        'completed': e.completed ? 1 : 0,
      });
      await txn.rawUpdate(
        'UPDATE tracks SET play_count = play_count + 1, last_played = ? WHERE id = ?',
        [ms, e.trackId],
      );
      return id;
    });
    _notify();
    return playId;
  }

  /// Final numbers for a play row once the track stops. Does not notify.
  Future<void> updatePlay(
    int playId, {
    required int listenedMs,
    required bool completed,
  }) async {
    await _db.update(
      'plays',
      {'listened_ms': listenedMs, 'completed': completed ? 1 : 0},
      where: 'id = ?',
      whereArgs: [playId],
    );
  }

  /// Visible tracks for [ids], in the order given; unknown and hidden ids are
  /// omitted. Queries run in chunks of 500.
  Future<List<Track>> tracksByIds(Iterable<String> ids) async {
    final wanted = ids.toList();
    if (wanted.isEmpty) return [];
    final byId = <String, Track>{};
    for (var i = 0; i < wanted.length; i += 500) {
      final chunk = wanted.sublist(i, (i + 500).clamp(0, wanted.length));
      final rows = await _db.query(
        'tracks',
        where:
            'id IN (${_placeholders(chunk.length)}) AND hidden_at IS NULL AND ${youtubeShownSql()}',
        whereArgs: chunk,
      );
      for (final r in rows) {
        final track = Track.fromMap(r);
        byId[track.id] = track;
      }
    }
    return [
      for (final id in wanted)
        if (byId[id] != null) byId[id]!,
    ];
  }

  /// Likes or unlikes the song, on every copy of it (the Songs list shows one
  /// row per song). Recycle-bin copies follow too; purged ones are skipped.
  Future<void> setFavorite(String trackId, bool favorite) async {
    final now = favorite ? DateTime.now().millisecondsSinceEpoch : null;
    // Resolve the song key once through the primary key, then match the
    // indexed remote_unique_id; the expression form scans the whole table.
    final rows = await _db.query(
      'tracks',
      columns: ['remote_unique_id'],
      where: 'id = ?',
      whereArgs: [trackId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final remote = rows.first['remote_unique_id'] as String?;
    final keyed = remote != null && remote.isNotEmpty;
    await _db.rawUpdate(
      'UPDATE tracks SET favorite = ?, favorited_at = ? '
      'WHERE ${keyed ? 'remote_unique_id = ?' : "$_songKeySql = (SELECT $_songKeySql FROM tracks WHERE id = ?)"} '
      'AND (hidden_at IS NULL OR hidden_at > 0)',
      [favorite ? 1 : 0, now, keyed ? remote : trackId],
    );
    if (!_favoriteChanges.isClosed) _favoriteChanges.add(null);
  }

  /// Liked songs: visible favorites, one row per song, most recently liked
  /// first. Songs liked before favorited_at existed sort last, by title.
  Future<List<Track>> likedTracks() async {
    final rows = await _db.rawQuery(
      'SELECT * FROM (${_uniqueSongsSql("WHERE hidden_at IS NULL AND favorite = 1$_youtubeVisibilitySql")}) '
      'ORDER BY favorited_at IS NULL, favorited_at DESC, '
      'title COLLATE NOCASE, id',
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Sets local_path to NULL once the file has been deleted, and clears
  /// downloaded_at so a later download stamps it again (G).
  Future<void> clearLocalPaths(Iterable<String> trackIds) async {
    final ids = trackIds.toList();
    if (ids.isEmpty) return;
    for (var i = 0; i < ids.length; i += 500) {
      final chunk = ids.sublist(i, (i + 500).clamp(0, ids.length));
      await _db.update(
        'tracks',
        {'local_path': null, 'downloaded_at': null},
        // A device song's path is its file, not a download: never cleared.
        where: 'id IN (${_placeholders(chunk.length)}) AND $_appOwnedSql',
        whereArgs: chunk,
      );
    }
    _notify();
  }

  /// Newest message id stored for a chat, or 0 when it has no tracks (F).
  Future<int> maxMessageId(int chatId) async {
    final rows = await _db.rawQuery(
      'SELECT MAX(message_id) AS m FROM tracks WHERE chat_id = ?',
      [chatId],
    );
    return (rows.first['m'] as int?) ?? 0;
  }

  /// Sum of file_size over tracks that have a local file (G).
  Future<int> downloadedBytes({int? chatId}) async {
    final rows = await _db.rawQuery(
      'SELECT COALESCE(SUM(file_size), 0) AS total FROM tracks '
      "WHERE local_path IS NOT NULL AND local_path != '' AND $_appOwnedSql"
      '${chatId == null ? '' : ' AND chat_id = ?'}',
      [?chatId],
    );
    return (rows.first['total'] as num?)?.toInt() ?? 0;
  }

  /// Downloaded tracks, least recently used first (G).
  Future<List<Track>> downloadedTracksLru({int? chatId}) async {
    final rows = await _db.query(
      'tracks',
      where:
          "local_path IS NOT NULL AND local_path != '' AND $_appOwnedSql"
          '${chatId == null ? '' : ' AND chat_id = ?'}',
      whereArgs: chatId == null ? null : [chatId],
      orderBy: 'COALESCE(last_played, downloaded_at, 0) ASC, id',
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Downloaded tracks in library order, optionally for one chat (G, A).
  Future<List<Track>> downloadedTracks({int? chatId}) async {
    final rows = await _db.query(
      'tracks',
      where:
          "local_path IS NOT NULL AND local_path != '' AND $_appOwnedSql"
          '${chatId == null ? '' : ' AND chat_id = ?'}',
      whereArgs: chatId == null ? null : [chatId],
      orderBy:
          'artist COLLATE NOCASE, album COLLATE NOCASE, '
          'track_number IS NULL, track_number, title COLLATE NOCASE, id',
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Visible tracks (not in the recycle bin, not purged) that have no cover
  /// yet. The cover loader asks Telegram for these.
  Future<List<Track>> tracksWithoutCover() async {
    final rows = await _db.query(
      'tracks',
      where:
          "hidden_at IS NULL AND (cover_path IS NULL OR cover_path = '') "
          'AND $_telegramOnlySql',
      orderBy: 'id',
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Tracks whose file tags have not been read yet but are downloaded.
  Future<List<Track>> tracksNeedingTags() async {
    final rows = await _db.query(
      'tracks',
      where: "tags_read = 0 AND local_path IS NOT NULL AND local_path != ''",
      orderBy: 'date_added, id',
    );
    return rows.map(Track.fromMap).toList();
  }

  // ---- source chats ----

  Future<List<SourceChat>> sourceChats() async {
    final rows = await _db.rawQuery('''
      SELECT c.chat_id, c.title, c.last_synced,
             (SELECT COUNT(*) FROM tracks t
               WHERE t.chat_id = c.chat_id AND t.hidden_at IS NULL)
               AS track_count
      FROM source_chats c
      ORDER BY c.title COLLATE NOCASE
    ''');
    return rows
        .map(
          (r) => SourceChat(
            chatId: r['chat_id'] as int,
            title: r['title'] as String,
            lastSynced: r['last_synced'] == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(r['last_synced'] as int),
            trackCount: r['track_count'] as int,
          ),
        )
        .toList();
  }

  Future<void> addSourceChat(int chatId, String title) async {
    await _db.rawInsert(
      'INSERT INTO source_chats (chat_id, title) VALUES (?, ?) '
      'ON CONFLICT(chat_id) DO UPDATE SET title = excluded.title',
      [chatId, title],
    );
    _notify();
  }

  /// Removes the chat and all of its tracks, with their lyrics, export
  /// records and playlist memberships. Other chats are untouched.
  Future<void> removeSourceChat(int chatId) async {
    await _db.transaction((txn) async {
      const inChat = 'IN (SELECT id FROM tracks WHERE chat_id = ?)';
      await txn.rawDelete('DELETE FROM lyrics WHERE track_id $inChat', [
        chatId,
      ]);
      await txn.rawDelete('DELETE FROM track_exports WHERE track_id $inChat', [
        chatId,
      ]);
      await txn.rawDelete(
        'DELETE FROM playlist_tracks WHERE track_id $inChat',
        [chatId],
      );
      await txn.rawDelete('DELETE FROM plays WHERE track_id $inChat', [chatId]);
      await txn.delete('tracks', where: 'chat_id = ?', whereArgs: [chatId]);
      await txn.delete(
        'source_chats',
        where: 'chat_id = ?',
        whereArgs: [chatId],
      );
    });
    _notify();
  }

  /// Syncs the device songs with the scan [scanned] (the songs that exist now
  /// and are not in an excluded folder). Upserts them, keeping the user's data
  /// (play counts, likes, hidden state, tags once read). Then removes the
  /// device rows that are not in [scanned]. Only rows are removed, never the
  /// files. Returns the number of rows removed.
  ///
  /// Call only after a successful scan: an empty list then means "no songs".
  Future<int> syncDeviceTracks(
    List<Track> scanned, {
    void Function(int done, int total)? onProgress,
  }) async {
    final sw = Stopwatch()..start();
    final keep = <String>{for (final t in scanned) t.id};
    const chunk = 300;
    var written = 0;
    for (var i = 0; i < scanned.length; i += chunk) {
      final end = (i + chunk).clamp(0, scanned.length);
      await upsertTracks(scanned.sublist(i, end), notify: false);
      written += lastUpsertChanged;
      onProgress?.call(end, scanned.length);
      // Let queued reads (Home, the UI) run between chunks.
      await Future<void>.delayed(Duration.zero);
    }

    final existing = await _db.query(
      'tracks',
      columns: ['id'],
      where: "source = 'device'",
    );
    final gone = [
      for (final r in existing)
        if (!keep.contains(r['id'] as String)) r['id'] as String,
    ];
    if (gone.isNotEmpty) {
      await _db.transaction((txn) async {
        for (var i = 0; i < gone.length; i += 500) {
          final part = gone.sublist(i, (i + 500).clamp(0, gone.length));
          final marks = _placeholders(part.length);
          final inTracks = 'IN ($marks)';
          await txn.rawDelete(
            'DELETE FROM lyrics WHERE track_id $inTracks',
            part,
          );
          await txn.rawDelete(
            'DELETE FROM track_exports WHERE track_id $inTracks',
            part,
          );
          await txn.rawDelete(
            'DELETE FROM track_analysis WHERE track_id $inTracks',
            part,
          );
          await txn.rawDelete(
            'DELETE FROM playlist_tracks WHERE track_id $inTracks',
            part,
          );
          await txn.rawDelete(
            'DELETE FROM plays WHERE track_id $inTracks',
            part,
          );
          await txn.rawDelete('DELETE FROM tracks WHERE id $inTracks', part);
        }
      });
    }
    if (written > 0 || gone.isNotEmpty) _notify();
    Diagnostics.log(
      'db',
      'device sync: ${scanned.length} scanned, $written changed, '
      '${gone.length} removed, ${sw.elapsedMilliseconds} ms',
    );
    return gone.length;
  }

  /// Number of visible YouTube songs in the library.
  Future<int> youtubeTrackCount() async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS n FROM tracks WHERE source = 'youtube' AND hidden_at IS NULL "
      'AND ${libraryShownSql()}',
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// True when a Telegram session left its data here: at least one source
  /// chat or one Telegram song. Used once to keep Telegram on for users who
  /// had it before the Telegram switch existed.
  Future<bool> hasTelegramSession() async {
    final rows = await _db.rawQuery(
      "SELECT (EXISTS (SELECT 1 FROM source_chats) "
      "OR EXISTS (SELECT 1 FROM tracks WHERE source = 'telegram')) AS found",
    );
    return ((rows.first['found'] as int?) ?? 0) == 1;
  }

  /// Number of visible device songs.
  Future<int> deviceTrackCount() async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS n FROM tracks WHERE source = 'device' AND hidden_at IS NULL",
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// Removes every track and source chat (used on logout: the Telegram
  /// database is gone, so the rows no longer point at anything).
  Future<void> clearAll() async {
    await _db.transaction((txn) async {
      await txn.delete('lyrics');
      await txn.delete('track_exports');
      await txn.delete('playlist_tracks');
      await txn.delete('playlists');
      await txn.delete('plays');
      await txn.delete('search_history');
      await txn.delete('tracks');
      await txn.delete('source_chats');
    });
    _notify();
  }

  Future<void> setLastSynced(int chatId, DateTime when) async {
    await _db.update(
      'source_chats',
      {'last_synced': when.millisecondsSinceEpoch},
      where: 'chat_id = ?',
      whereArgs: [chatId],
    );
    _notify();
  }

  Future<void> close() async {
    await _db.close();
    await _changes.close();
    await _favoriteChanges.close();
  }

  // ---- helpers ----

  static String _placeholders(int n) => List.filled(n, '?').join(', ');

  /// Escapes LIKE wildcards; use with `ESCAPE '\'`.
  static String _escapeLike(String s) =>
      s.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');

  /// Identifies one song across chats. A forwarded or re-posted copy of the
  /// same audio file shares Telegram's remote unique id; rows without one fall
  /// back to the metadata.
  static const _songKeySql =
      "COALESCE(NULLIF(remote_unique_id, ''), "
      "'meta|' || lower(title) || '|' || lower(artist) || '|' || "
      'duration_ms || \'|\' || file_size)';

  /// Public alias of [_songKeySql] for DAOs that collapse duplicate copies.
  static const String songKeySql = _songKeySql;

  /// Ranks the copies of one song: downloaded copies first, then the earliest
  /// added. MIN() over this picks the representative row.
  static const _representativeRankSql =
      "(CASE WHEN local_path IS NULL OR local_path = '' THEN 1 ELSE 0 END) "
      '* 10000000000000 + date_added';

  /// One row per song among the rows matching [where] (a `WHERE ...` clause,
  /// or empty). Filters apply before the collapse, so a filtered view still
  /// shows its copy. Uses a bare MIN() column, not a window function, so it
  /// runs on the older SQLite builds shipped with Android.
  static String _uniqueSongsSql(String where) =>
      '''
      SELECT tracks.*, MIN($_representativeRankSql) AS representative_rank
      FROM tracks $where
      GROUP BY $_songKeySql''';

  /// Sets [path] as the cover only when the track has none (Telegram thumbnail).
  Future<void> setCoverPathIfEmpty(String trackId, String path) async {
    final n = await _db.rawUpdate(
      "UPDATE tracks SET cover_path = ? "
      "WHERE id = ? AND (cover_path IS NULL OR cover_path = '')",
      [path, trackId],
    );
    if (n > 0) _notify();
  }
}
