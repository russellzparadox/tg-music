import 'package:sqflite/sqflite.dart';

import '../core/models/track.dart';
import 'library_repository.dart';

/// The recycle bin (package J): hidden tracks keep their rows and playlist
/// memberships, so restore brings them back. Hidden tracks are excluded from
/// every library query (see [LibraryRepository.tracks]).
class RecycleBinDao {
  RecycleBinDao(this.repo);
  final LibraryRepository repo;

  Database get _db => repo.database;

  static const _chunk = 500;

  /// Hides the tracks. A track already hidden keeps its original time.
  Future<void> hide(List<String> trackIds) async {
    if (trackIds.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _inChunks(trackIds, (ids, ph) => _db.rawUpdate(
          'UPDATE tracks SET hidden_at = COALESCE(hidden_at, ?) '
          'WHERE id IN ($ph)',
          [now, ...ids],
        ));
    repo.notifyChanged();
  }

  /// Makes the tracks visible again. Purged tombstones (see [purge]) are not
  /// hidden tracks, so they stay gone.
  Future<void> restore(List<String> trackIds) async {
    if (trackIds.isEmpty) return;
    await _inChunks(trackIds, (ids, ph) => _db.rawUpdate(
          'UPDATE tracks SET hidden_at = NULL '
          'WHERE id IN ($ph) AND hidden_at > 0',
          ids,
        ));
    repo.notifyChanged();
  }

  /// Hidden tracks, most recently hidden first. Tombstones (hidden_at = -1,
  /// see [purge]) are left out.
  Future<List<Track>> hiddenTracks() async {
    final rows = await _db.query(
      'tracks',
      where: 'hidden_at IS NOT NULL AND hidden_at > 0',
      orderBy: 'hidden_at DESC, id',
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Permanently deletes the tracks: playlist memberships, lyrics and export
  /// records go, and each track row stays as a tombstone (hidden_at = -1) with
  /// no local file. The row must stay: a sync that finds no row would import
  /// the track again. Play history is kept. One transaction.
  Future<void> purge(List<String> trackIds) async {
    if (trackIds.isEmpty) return;
    await _db.transaction((txn) async {
      for (var i = 0; i < trackIds.length; i += _chunk) {
        final ids = trackIds.sublist(i, (i + _chunk).clamp(0, trackIds.length));
        final ph = List.filled(ids.length, '?').join(', ');
        await txn.rawDelete(
            'DELETE FROM playlist_tracks WHERE track_id IN ($ph)', ids);
        await txn.rawDelete('DELETE FROM lyrics WHERE track_id IN ($ph)', ids);
        await txn.rawDelete(
            'DELETE FROM track_exports WHERE track_id IN ($ph)', ids);
        // A device song keeps its path: its file is the user's, not a copy the
        // app made, so only the row is tombstoned.
        await txn.rawUpdate(
            'UPDATE tracks SET hidden_at = -1, '
            "local_path = CASE WHEN source = 'device' THEN local_path ELSE NULL END, "
            "downloaded_at = CASE WHEN source = 'device' THEN downloaded_at ELSE NULL END, "
            'favorite = 0, favorited_at = NULL '
            'WHERE id IN ($ph)',
            ids);
      }
    });
    repo.notifyChanged();
  }

  /// Deletes the track rows with their playlist memberships, lyrics and export
  /// records. Used for a delete from chat, where the rows may be re-imported
  /// by sync; for the recycle bin's Empty use [purge]. Play history is kept.
  Future<void> removeRows(List<String> trackIds) async {
    if (trackIds.isEmpty) return;
    await _db.transaction((txn) async {
      for (var i = 0; i < trackIds.length; i += _chunk) {
        final ids = trackIds.sublist(i, (i + _chunk).clamp(0, trackIds.length));
        final ph = List.filled(ids.length, '?').join(', ');
        await txn.rawDelete(
            'DELETE FROM playlist_tracks WHERE track_id IN ($ph)', ids);
        await txn.rawDelete('DELETE FROM lyrics WHERE track_id IN ($ph)', ids);
        await txn.rawDelete(
            'DELETE FROM track_exports WHERE track_id IN ($ph)', ids);
        await txn.rawDelete('DELETE FROM tracks WHERE id IN ($ph)', ids);
      }
    });
    repo.notifyChanged();
  }

  Future<void> _inChunks(
    List<String> trackIds,
    Future<int> Function(List<String> ids, String placeholders) run,
  ) async {
    for (var i = 0; i < trackIds.length; i += _chunk) {
      final ids = trackIds.sublist(i, (i + _chunk).clamp(0, trackIds.length));
      await run(ids, List.filled(ids.length, '?').join(', '));
    }
  }
}
