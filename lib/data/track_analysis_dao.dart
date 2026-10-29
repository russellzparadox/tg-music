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

  /// Ids with a current analysis, without reading or decoding the JSON.
  Future<Set<String>> analyzedIds() async {
    final rows = await repo.database.query(
      'track_analysis',
      columns: ['track_id'],
      where: 'version >= ?',
      whereArgs: [TrackAnalysis.currentVersion],
    );
    return {for (final row in rows) row['track_id'] as String};
  }

  /// A cheap fingerprint of the current rows: changes whenever one is added,
  /// removed or re-analyzed. Used to reuse decoded results between reads.
  Future<String> generation() async {
    final rows = await repo.database.rawQuery(
      'SELECT COUNT(*) AS c, MAX(analyzed_at) AS m FROM track_analysis '
      'WHERE version >= ?',
      [TrackAnalysis.currentVersion],
    );
    final row = rows.first;
    return '${row['c']}:${row['m']}';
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
