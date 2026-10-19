import 'package:sqflite/sqflite.dart';

import '../core/models/track.dart';
import 'library_repository.dart';

/// A user playlist as listed on the Playlists tab.
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.trackCount,
    required this.updatedAt,
    this.coverPaths = const [],
  });

  final int id;
  final String name;
  final int trackCount;
  final DateTime updatedAt;

  /// Up to four cover paths of the first tracks, for the mosaic thumbnail.
  final List<String> coverPaths;
}

/// Playlist storage (feature B). Wraps [LibraryRepository.database] so the
/// repository itself stays free of playlist code.
///
/// Membership rows reference tracks by id without a foreign key, so a
/// re-sync never drops a song from a playlist. Positions are dense (0..n-1)
/// and rewritten on every remove and reorder.
class PlaylistDao {
  PlaylistDao(this.repo);
  final LibraryRepository repo;

  Database get _db => repo.database;

  /// All playlists, most recently changed first, with their track counts
  /// and cover paths. Membership rows whose track is gone are not counted.
  Future<List<Playlist>> playlists() async {
    final rows = await _db.rawQuery('''
      SELECT p.id, p.name, p.updated_at,
        (SELECT COUNT(*) FROM playlist_tracks pt
           JOIN tracks t ON t.id = pt.track_id
          WHERE pt.playlist_id = p.id AND t.hidden_at IS NULL
            AND ${repo.youtubeShownSql('t.')}) AS track_count
      FROM playlists p
      ORDER BY p.updated_at DESC, p.id DESC
    ''');
    final covers = await _db.rawQuery('''
      SELECT pt.playlist_id, t.cover_path
      FROM playlist_tracks pt
      JOIN tracks t ON t.id = pt.track_id
      WHERE t.cover_path IS NOT NULL AND t.cover_path != ''
        AND t.hidden_at IS NULL AND ${repo.youtubeShownSql('t.')}
      ORDER BY pt.playlist_id, pt.position
    ''');
    final coverMap = <int, List<String>>{};
    for (final row in covers) {
      final id = row['playlist_id'] as int;
      final list = coverMap.putIfAbsent(id, () => []);
      if (list.length < 4) list.add(row['cover_path'] as String);
    }
    return [
      for (final r in rows)
        Playlist(
          id: r['id'] as int,
          name: r['name'] as String,
          trackCount: r['track_count'] as int,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            r['updated_at'] as int,
          ),
          coverPaths: coverMap[r['id'] as int] ?? const [],
        ),
    ];
  }

  /// Creates a playlist. The name is trimmed; an empty name throws
  /// [ArgumentError]. Duplicate names are allowed.
  Future<Playlist> create(String name) async {
    final clean = _cleanName(name);
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await _db.insert('playlists', {
      'name': clean,
      'created_at': now,
      'updated_at': now,
    });
    repo.notifyChanged();
    return Playlist(
      id: id,
      name: clean,
      trackCount: 0,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(now),
    );
  }

  Future<void> rename(int id, String name) async {
    final clean = _cleanName(name);
    await _db.update(
      'playlists',
      {'name': clean, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
    repo.notifyChanged();
  }

  /// Deletes the playlist; its membership rows go with it (cascade).
  Future<void> delete(int id) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'playlist_tracks',
        where: 'playlist_id = ?',
        whereArgs: [id],
      );
      await txn.delete('playlists', where: 'id = ?', whereArgs: [id]);
    });
    repo.notifyChanged();
  }

  /// Tracks in playlist order. Members whose track row is gone or hidden
  /// (recycle bin) are omitted.
  Future<List<Track>> tracks(int playlistId) async {
    final rows = await _db.rawQuery(
      'SELECT t.* FROM playlist_tracks pt '
      'JOIN tracks t ON t.id = pt.track_id '
      'WHERE pt.playlist_id = ? AND t.hidden_at IS NULL '
      'AND ${repo.youtubeShownSql('t.')} '
      'ORDER BY pt.position',
      [playlistId],
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Appends tracks in the given order, skipping ids already in the playlist.
  /// Returns the number of tracks actually added.
  Future<int> addTracks(int playlistId, List<String> trackIds) async {
    var added = 0;
    await _db.transaction((txn) async {
      final existing = await _memberIds(txn, playlistId);
      final maxRow = await txn.rawQuery(
        'SELECT COALESCE(MAX(position), -1) AS m FROM playlist_tracks '
        'WHERE playlist_id = ?',
        [playlistId],
      );
      var next = (maxRow.first['m'] as int) + 1;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final id in trackIds) {
        if (!existing.add(id)) continue; // already present or repeated here
        await txn.insert('playlist_tracks', {
          'playlist_id': playlistId,
          'track_id': id,
          'position': next++,
          'added_at': now,
        });
        added++;
      }
      if (added > 0) {
        await txn.update(
          'playlists',
          {'updated_at': now},
          where: 'id = ?',
          whereArgs: [playlistId],
        );
      }
    });
    repo.notifyChanged();
    return added;
  }

  /// Removes one track and renumbers the remaining positions densely.
  Future<void> removeTrack(int playlistId, String trackId) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'playlist_tracks',
        where: 'playlist_id = ? AND track_id = ?',
        whereArgs: [playlistId, trackId],
      );
      await _renumber(txn, playlistId);
      await txn.update(
        'playlists',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [playlistId],
      );
    });
    repo.notifyChanged();
  }

  /// Moves the item at [oldIndex] to [newIndex] using the Flutter
  /// ReorderableListView convention: when moving down, [newIndex] refers to
  /// the list before the item was removed, so it is decremented here.
  ///
  /// The indices count the visible list (what [tracks] returns). Hidden
  /// members (recycle bin) and members whose track row is gone keep their
  /// slots in the stored order; only the visible ones move among themselves.
  Future<void> reorder(int playlistId, int oldIndex, int newIndex) async {
    await _db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT pt.track_id, (t.id IS NOT NULL AND t.hidden_at IS NULL) AS vis '
        'FROM playlist_tracks pt LEFT JOIN tracks t ON t.id = pt.track_id '
        'WHERE pt.playlist_id = ? ORDER BY pt.position',
        [playlistId],
      );
      final all = [for (final r in rows) r['track_id'] as String];
      // Stored slots of the visible members, in list order.
      final slots = [
        for (var i = 0; i < rows.length; i++)
          if (rows[i]['vis'] == 1) i,
      ];
      final visible = [for (final i in slots) all[i]];
      if (oldIndex < 0 || oldIndex >= visible.length) return;
      var target = newIndex;
      if (target > oldIndex) target -= 1;
      if (target < 0 || target >= visible.length || target == oldIndex) return;
      final moved = visible.removeAt(oldIndex);
      visible.insert(target, moved);
      for (var k = 0; k < slots.length; k++) {
        all[slots[k]] = visible[k];
      }
      final batch = txn.batch();
      for (var i = 0; i < all.length; i++) {
        batch.update(
          'playlist_tracks',
          {'position': i},
          where: 'playlist_id = ? AND track_id = ?',
          whereArgs: [playlistId, all[i]],
        );
      }
      await batch.commit(noResult: true);
      await txn.update(
        'playlists',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [playlistId],
      );
    });
    repo.notifyChanged();
  }

  /// Ids of the playlists that contain [trackId] (check marks in the sheet).
  Future<Set<int>> playlistsContaining(String trackId) async {
    final rows = await _db.query(
      'playlist_tracks',
      columns: ['playlist_id'],
      where: 'track_id = ?',
      whereArgs: [trackId],
    );
    return {for (final r in rows) r['playlist_id'] as int};
  }

  Future<Set<String>> _memberIds(DatabaseExecutor db, int playlistId) async {
    final rows = await db.query(
      'playlist_tracks',
      columns: ['track_id'],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
    );
    return {for (final r in rows) r['track_id'] as String};
  }

  Future<void> _renumber(DatabaseExecutor db, int playlistId) async {
    await db.rawUpdate(
      'UPDATE playlist_tracks SET position = ('
      '  SELECT COUNT(*) FROM playlist_tracks p2'
      '  WHERE p2.playlist_id = playlist_tracks.playlist_id'
      '    AND p2.position < playlist_tracks.position'
      ') WHERE playlist_id = ?',
      [playlistId],
    );
  }

  String _cleanName(String name) {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError.value(name, 'name', 'is empty');
    return clean;
  }
}
