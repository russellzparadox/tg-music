import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import 'library_repository.dart';

/// Records which tracks were copied to the phone's Music folder (feature A),
/// wrapping [LibraryRepository.database].
class ExportDao {
  ExportDao(this.repo);
  final LibraryRepository repo;

  /// SQLite caps bound variables per statement, so large id sets are queried
  /// in chunks of this size.
  static const _chunk = 500;

  /// Map of track id to exported uri, for the ids that were exported.
  Future<Map<String, String>> exportedUris(Iterable<String> trackIds) async {
    final ids = trackIds.toList();
    final out = <String, String>{};
    for (var i = 0; i < ids.length; i += _chunk) {
      final part = ids.sublist(i, math.min(i + _chunk, ids.length));
      final rows = await repo.database.query(
        'track_exports',
        columns: ['track_id', 'uri'],
        where: 'track_id IN (${List.filled(part.length, '?').join(',')})',
        whereArgs: part,
      );
      for (final r in rows) {
        out[r['track_id'] as String] = r['uri'] as String;
      }
    }
    return out;
  }

  Future<void> put(String trackId, String uri, String relativePath) async {
    await repo.database.insert(
      'track_exports',
      {
        'track_id': trackId,
        'uri': uri,
        'relative_path': relativePath,
        'exported_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    repo.notifyChanged();
  }

  /// Forgets that [trackId] was exported, e.g. when the copy was deleted.
  Future<void> remove(String trackId) async {
    await repo.database.delete(
      'track_exports',
      where: 'track_id = ?',
      whereArgs: [trackId],
    );
    repo.notifyChanged();
  }

  Future<bool> isExported(String trackId) async =>
      (await exportedUris([trackId])).isNotEmpty;

  /// True when another track was already exported to [relativePath]. Used to
  /// pick a free file name (` (2)`, ` (3)`...) before a new copy is made.
  Future<bool> relativePathTakenByOther(
    String relativePath,
    String trackId,
  ) async {
    final rows = await repo.database.query(
      'track_exports',
      columns: ['track_id'],
      where: 'relative_path = ? AND track_id != ?',
      whereArgs: [relativePath, trackId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }
}
