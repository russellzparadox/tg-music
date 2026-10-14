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

  /// Makes the tracks visible again.
  Future<void> restore(List<String> trackIds) async {
    if (trackIds.isEmpty) return;
    await _inChunks(trackIds, (ids, ph) => _db.rawUpdate(
          'UPDATE tracks SET hidden_at = NULL WHERE id IN ($ph)',
          ids,
        ));
    repo.notifyChanged();
  }

  /// Hidden tracks, most recently hidden first.
  Future<List<Track>> hiddenTracks() async {
    final rows = await _db.query(
      'tracks',
      where: 'hidden_at IS NOT NULL',
      orderBy: 'hidden_at DESC, id',
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Deletes the track rows with their playlist memberships, lyrics and export
  /// records. Used after a permanent delete; play history is kept.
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
