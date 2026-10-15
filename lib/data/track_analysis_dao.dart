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
