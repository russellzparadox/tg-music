import 'package:sqflite/sqflite.dart';

import '../audio/track_analysis.dart';
import 'library_repository.dart';

/// Cached AutoMix analysis per track (schema v4, table `track_analysis`).
class TrackAnalysisDao {
  TrackAnalysisDao(this.repo);
  final LibraryRepository repo;

  /// The stored analysis, whatever its version; null when none or unreadable.
  Future<TrackAnalysis?> get(String trackId) async {
    final rows = await repo.database.query(
      'track_analysis',
      where: 'track_id = ?',
      whereArgs: [trackId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final decoded = TrackAnalysis.decode(row['json'] as String);
    if (decoded == null) return null;
    return TrackAnalysis.fromJson(
      decoded.toJson(),
      version: (row['version'] as num).toInt(),
    );
  }

  /// Every stored analysis whose version is current, keyed by track id.
  Future<Map<String, TrackAnalysis>> allCurrent() async {
    final rows = await repo.database.query(
      'track_analysis',
      where: 'version >= ?',
      whereArgs: [TrackAnalysis.currentVersion],
    );
    final out = <String, TrackAnalysis>{};
    for (final row in rows) {
      final a = TrackAnalysis.decode(row['json'] as String);
      if (a != null) {
        out[row['track_id'] as String] = TrackAnalysis.fromJson(
          a.toJson(),
          version: (row['version'] as num).toInt(),
        )!;
      }
    }
    return out;
  }

  Future<void> put(String trackId, TrackAnalysis analysis) async {
    await repo.database.insert('track_analysis', {
      'track_id': trackId,
      'json': analysis.encode(),
      'analyzed_at': DateTime.now().millisecondsSinceEpoch,
      'version': analysis.version,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> delete(String trackId) => repo.database.delete(
    'track_analysis',
    where: 'track_id = ?',
    whereArgs: [trackId],
  );

  Future<int> count() async {
    final rows = await repo.database.rawQuery(
      'SELECT COUNT(*) AS c FROM track_analysis',
    );
    return (rows.first['c'] as num).toInt();
  }
}
