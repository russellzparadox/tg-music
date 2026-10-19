import 'dart:convert';
import 'dart:io' show gzip;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../core/diagnostics.dart';
import '../data/library_repository.dart';
import '../youtube/auth/yt_session.dart' show ytCookieKey;

/// What a backup file holds (from [BackupService.inspect]) or what a restore
/// applied (from [BackupService.restore]).
class BackupSummary {
  final int playlists,
      playlistTracks,
      plays,
      searches,
      favorites,
      settings,
      lyricsOffsets;

  /// Favorites whose track is not in the library yet (restore only). They are
  /// not inserted; a sync followed by another restore recovers them.
  final int skippedFavorites;

  const BackupSummary({
    this.playlists = 0,
    this.playlistTracks = 0,
    this.plays = 0,
    this.searches = 0,
    this.favorites = 0,
    this.settings = 0,
    this.lyricsOffsets = 0,
    this.skippedFavorites = 0,
  });
}

/// The SAF seam (storage access framework), faked in tests.
abstract class BackupFiles {
  /// Returns a display name/URI, null if the user cancelled.
  Future<String?> save(String suggestedName, Uint8List bytes);

  /// Null if the user cancelled.
  Future<Uint8List?> open();
}

/// Talks to `BackupChannel.kt`, which opens the system file picker
/// (ACTION_CREATE_DOCUMENT / ACTION_OPEN_DOCUMENT; no permission needed).
class ChannelBackupFiles implements BackupFiles {
  static const _channel = MethodChannel('com.amirhosin.tg_music/backup');

  @override
  Future<String?> save(String suggestedName, Uint8List bytes) => _call(
    () => _channel.invokeMethod<String?>('saveFile', {
      'name': suggestedName,
      'bytes': bytes,
    }),
  );

  @override
  Future<Uint8List?> open() =>
      _call(() => _channel.invokeMethod<Uint8List?>('openFile'));

  Future<T?> _call<T>(Future<T?> Function() body) async {
    try {
      return await body();
    } on MissingPluginException {
      throw StateError('Backup is not available on this device');
    } on PlatformException catch (e) {
      Diagnostics.log('backup', 'file picker failed: ${e.code} ${e.message}');
      throw StateError(e.message ?? 'The backup file could not be used');
    }
  }
}

/// Builds and restores `.tgmbackup` files: gzip-compressed JSON with
/// playlists, history, favorites, play stats, lyrics offsets and settings.
/// The SQLite file is never copied (a live copy is unsafe and large), tracks
/// are not included (they come back from Telegram sync), and the queue stays
/// device state.
class BackupService {
  BackupService(this.repo, this.prefs, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final LibraryRepository repo;
  final SharedPreferences prefs;
  final DateTime Function() _now;

  static const formatName = 'tg_music_backup';
  static const formatVersion = 1;
  static const schemaVersion = 3;

  static const _notABackup = 'This is not a TG Music backup';
  static const _newer = 'This backup was made by a newer app version';

  /// Device state that must not travel to another install: the queue, and
  /// the chat-delete permission (granted on this device, see
  /// recycle_bin_providers.dart). The YouTube Music sign-in cookie is a
  /// credential: it is never exported, and a restore never writes it.
  static bool _skipPref(String key) =>
      key.startsWith('queue_') ||
      key == 'allow_chat_delete' ||
      key == ytCookieKey;

  Future<Uint8List> buildBackup() async {
    final db = repo.database;
    final playlists = await db.query(
      'playlists',
      columns: ['id', 'name', 'created_at', 'updated_at'],
      orderBy: 'id',
    );
    final members = await db.query(
      'playlist_tracks',
      columns: ['playlist_id', 'track_id', 'position', 'added_at'],
      orderBy: 'playlist_id, position',
    );
    final plays = await db.query(
      'plays',
      columns: ['track_id', 'played_at', 'listened_ms', 'completed'],
      orderBy: 'played_at, id',
    );
    final searches = await db.query(
      'search_history',
      columns: ['query', 'used_at'],
      orderBy: 'used_at',
    );
    // Oldest like first, so restore can rebuild the Liked songs order.
    final favorites = await db.query(
      'tracks',
      columns: ['id'],
      where: 'favorite = 1',
      orderBy: 'favorited_at, id',
    );
    final stats = await db.query(
      'tracks',
      columns: ['id', 'play_count', 'last_played'],
      where: 'play_count > 0',
      orderBy: 'id',
    );
    final offsets = await db.query(
      'lyrics',
      columns: ['track_id', 'offset_ms'],
      where: 'offset_ms != 0',
      orderBy: 'track_id',
    );

    final doc = <String, Object?>{
      'format': formatName,
      'version': formatVersion,
      'createdAt': _now().millisecondsSinceEpoch,
      'schema': schemaVersion,
      'playlists': playlists,
      'playlist_tracks': members,
      'plays': plays,
      'search_history': searches,
      'favorites': [for (final r in favorites) r['id']],
      'track_stats': [
        for (final r in stats)
          {
            'track_id': r['id'],
            'play_count': r['play_count'],
            'last_played': r['last_played'],
          },
      ],
      'lyrics_offsets': offsets,
      'prefs': _exportPrefs(),
    };
    final bytes = gzip.encode(utf8.encode(jsonEncode(doc)));
    Diagnostics.log(
      'backup',
      'built ${bytes.length} bytes: ${playlists.length} playlists, ${plays.length} plays',
    );
    return Uint8List.fromList(bytes);
  }

  Map<String, Object?> _exportPrefs() {
    final out = <String, Object?>{};
    final keys = prefs.getKeys().toList()..sort();
    for (final key in keys) {
      if (_skipPref(key)) continue;
      final value = prefs.get(key);
      final tagged = switch (value) {
        bool v => {'t': 'bool', 'v': v},
        int v => {'t': 'int', 'v': v},
        double v => {'t': 'double', 'v': v},
        String v => {'t': 'string', 'v': v},
        List<Object?> v => {
          't': 'stringList',
          'v': [for (final e in v) e.toString()],
        },
        _ => null,
      };
      if (tagged != null) out[key] = tagged;
    }
    return out;
  }

  /// Decodes and validates [bytes] without writing anything.
  Future<BackupSummary> inspect(Uint8List bytes) async =>
      _summaryOf(_decode(bytes));

  Map<String, Object?> _decode(Uint8List bytes) {
    Object? doc;
    try {
      doc = jsonDecode(utf8.decode(gzip.decode(bytes)));
    } catch (_) {
      throw const FormatException(_notABackup);
    }
    if (doc is! Map<String, Object?> || doc['format'] != formatName) {
      throw const FormatException(_notABackup);
    }
    final version = doc['version'];
    if (version is! int) throw const FormatException(_notABackup);
    if (version > formatVersion) throw const FormatException(_newer);
    if (version != formatVersion) throw const FormatException(_notABackup);
    for (final key in const [
      'playlists',
      'playlist_tracks',
      'plays',
      'search_history',
      'favorites',
      'track_stats',
      'lyrics_offsets',
    ]) {
      final section = doc[key];
      if (section != null && section is! List) {
        throw const FormatException(_notABackup);
      }
    }
    final prefsSection = doc['prefs'];
    if (prefsSection != null && prefsSection is! Map) {
      throw const FormatException(_notABackup);
    }
    return doc;
  }

  static List<Object?> _list(Map<String, Object?> doc, String key) =>
      (doc[key] as List<Object?>?) ?? const [];

  static Map<String, Object?> _prefsOf(Map<String, Object?> doc) =>
      (doc['prefs'] as Map<String, Object?>?) ?? const {};

  BackupSummary _summaryOf(Map<String, Object?> doc) => BackupSummary(
    playlists: _list(doc, 'playlists').length,
    playlistTracks: _list(doc, 'playlist_tracks').length,
    plays: _list(doc, 'plays').length,
    searches: _list(doc, 'search_history').length,
    favorites: _list(doc, 'favorites').length,
    settings: _prefsOf(doc).keys.where((k) => !_skipPref(k)).length,
    lyricsOffsets: _list(doc, 'lyrics_offsets').length,
  );

  /// Replaces playlists, play history and search history with the backup's,
  /// applies favorites, play stats and lyrics offsets to tracks already in
  /// the library, then writes the settings. The database part runs in one
  /// transaction, so a failing restore leaves it unchanged.
  Future<BackupSummary> restore(Uint8List bytes) async {
    final doc = _decode(bytes);
    var favorites = 0, skipped = 0;
    await repo.database.transaction((txn) async {
      await txn.delete('playlist_tracks');
      await txn.delete('playlists');
      await txn.delete('plays');
      await txn.delete('search_history');
      // Stats are replaced, not merged: tracks missing from the backup start
      // from zero, like the play history that was just replaced.
      await txn.rawUpdate('UPDATE tracks SET play_count = 0, last_played = NULL');
      for (final row in _list(doc, 'playlists')) {
        final m = row as Map<String, Object?>;
        await txn.insert('playlists', {
          'id': m['id'],
          'name': m['name'],
          'created_at': m['created_at'],
          'updated_at': m['updated_at'],
        });
      }
      final playBatch = txn.batch();
      for (final row in _list(doc, 'plays')) {
        final m = row as Map<String, Object?>;
        playBatch.insert('plays', {
          'track_id': m['track_id'],
          'played_at': m['played_at'],
          'listened_ms': m['listened_ms'],
          'completed': m['completed'],
        });
      }
      await playBatch.commit(noResult: true);
      final memberBatch = txn.batch();
      for (final row in _list(doc, 'playlist_tracks')) {
        final m = row as Map<String, Object?>;
        memberBatch.insert('playlist_tracks', {
          'playlist_id': m['playlist_id'],
          'track_id': m['track_id'],
          'position': m['position'],
          'added_at': m['added_at'],
        });
      }
      await memberBatch.commit(noResult: true);
      for (final row in _list(doc, 'search_history')) {
        final m = row as Map<String, Object?>;
        await txn.insert('search_history', {
          'query': m['query'],
          'used_at': m['used_at'],
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      // Favorites keep their order: the list is oldest first, so the i-th one
      // gets a time just before the next. A time the track already has wins.
      final favList = _list(doc, 'favorites');
      final nowMs = _now().millisecondsSinceEpoch;
      for (var i = 0; i < favList.length; i++) {
        final changed = await txn.rawUpdate(
          'UPDATE tracks SET favorite = 1, '
          'favorited_at = COALESCE(favorited_at, ?) WHERE id = ?',
          [nowMs - (favList.length - i), favList[i] as String],
        );
        if (changed > 0) {
          favorites++;
        } else {
          skipped++;
        }
      }
      for (final row in _list(doc, 'track_stats')) {
        final m = row as Map<String, Object?>;
        await txn.update(
          'tracks',
          {'play_count': m['play_count'], 'last_played': m['last_played']},
          where: 'id = ?',
          whereArgs: [m['track_id'] as String],
        );
      }
      for (final row in _list(doc, 'lyrics_offsets')) {
        final m = row as Map<String, Object?>;
        // Same placeholder rule as LyricsDao.setOffsetMs: a track without
        // cached lyrics gets a 'none' row with fetched_at 0, which still
        // reads as "look the lyrics up". Update-then-insert instead of
        // ON CONFLICT upsert: Android 9's system SQLite (3.22) lacks it.
        final trackId = m['track_id'] as String;
        final offset = m['offset_ms'] as int;
        final changed = await txn.update(
          'lyrics',
          {'offset_ms': offset},
          where: 'track_id = ?',
          whereArgs: [trackId],
        );
        if (changed == 0) {
          await txn.insert('lyrics', {
            'track_id': trackId,
            'source': 'none',
            'fetched_at': 0,
            'offset_ms': offset,
          });
        }
      }
    });
    repo.notifyChanged();

    var settings = 0;
    for (final entry in _prefsOf(doc).entries) {
      if (_skipPref(entry.key)) continue;
      if (await _writePref(entry.key, entry.value)) settings++;
    }
    await prefs.reload();

    final summary = _summaryOf(doc);
    final result = BackupSummary(
      playlists: summary.playlists,
      playlistTracks: summary.playlistTracks,
      plays: summary.plays,
      searches: summary.searches,
      favorites: favorites,
      settings: settings,
      lyricsOffsets: summary.lyricsOffsets,
      skippedFavorites: skipped,
    );
    Diagnostics.log(
      'backup',
      'restored ${result.playlists} playlists, ${result.plays} plays, $favorites favorites ($skipped skipped), $settings settings',
    );
    return result;
  }

  /// Writes one tagged pref; false for an unknown type or a mismatched value.
  Future<bool> _writePref(String key, Object? tagged) async {
    if (tagged is! Map) return false;
    final v = tagged['v'];
    switch (tagged['t']) {
      case 'bool':
        if (v is! bool) return false;
        return prefs.setBool(key, v);
      case 'int':
        if (v is! int) return false;
        return prefs.setInt(key, v);
      case 'double':
        if (v is! num) return false;
        return prefs.setDouble(key, v.toDouble());
      case 'string':
        if (v is! String) return false;
        return prefs.setString(key, v);
      case 'stringList':
        if (v is! List) return false;
        return prefs.setStringList(key, [for (final e in v) e.toString()]);
      default:
        return false;
    }
  }

  /// `tg-music-backup-YYYY-MM-DD.tgmbackup` for today.
  String suggestedFileName() {
    final d = _now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'tg-music-backup-${d.year}-${two(d.month)}-${two(d.day)}.tgmbackup';
  }
}
