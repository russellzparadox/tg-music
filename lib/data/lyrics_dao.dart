import 'library_repository.dart';

/// One cached lyrics row (feature E). [source] is 'lrclib', 'embedded' or
/// 'none'; [syncedLrc] and [plain] are null when the source has no such text.
class LyricsRow {
  const LyricsRow({
    required this.trackId,
    required this.source,
    this.syncedLrc,
    this.plain,
    this.instrumental = false,
    required this.fetchedAt,
    this.offsetMs = 0,
  });

  final String trackId;
  final String source;
  final String? syncedLrc;
  final String? plain;
  final bool instrumental;
  final DateTime fetchedAt;

  /// Per-track timing shift (feature H). Positive shows lines later. Read
  /// only: [LyricsDao.put] never writes it; [LyricsDao.setOffsetMs] does.
  final int offsetMs;
}

/// Lyrics cache storage (feature E), wrapping [LibraryRepository.database].
class LyricsDao {
  LyricsDao(this.repo);
  final LibraryRepository repo;

  Future<LyricsRow?> get(String trackId) async {
    final rows = await repo.database.query(
      'lyrics',
      where: 'track_id = ?',
      whereArgs: [trackId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final m = rows.first;
    return LyricsRow(
      trackId: m['track_id'] as String,
      source: m['source'] as String,
      syncedLrc: m['synced_lrc'] as String?,
      plain: m['plain'] as String?,
      instrumental: (m['instrumental'] as int) == 1,
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(m['fetched_at'] as int),
      offsetMs: (m['offset_ms'] as int?) ?? 0,
    );
  }

  /// Stores the lookup result for the track. An upsert that leaves
  /// `offset_ms` alone, so refreshing lyrics keeps the user's timing fix.
  Future<void> put(LyricsRow row) async {
    await repo.database.rawInsert(
      'INSERT INTO lyrics '
      '(track_id, source, synced_lrc, plain, instrumental, fetched_at) '
      'VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(track_id) DO UPDATE SET source = excluded.source, '
      'synced_lrc = excluded.synced_lrc, plain = excluded.plain, '
      'instrumental = excluded.instrumental, '
      'fetched_at = excluded.fetched_at',
      [
        row.trackId,
        row.source,
        row.syncedLrc,
        row.plain,
        row.instrumental ? 1 : 0,
        row.fetchedAt.millisecondsSinceEpoch,
      ],
    );
  }

  /// Largest timing shift either way, in milliseconds.
  static const int maxOffsetMs = 30000;

  /// The track's lyrics timing shift; 0 when nothing is stored.
  Future<int> offsetMs(String trackId) async {
    final rows = await repo.database.query(
      'lyrics',
      columns: ['offset_ms'],
      where: 'track_id = ?',
      whereArgs: [trackId],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return (rows.first['offset_ms'] as int?) ?? 0;
  }

  /// Saves the timing shift, clamped to +-[maxOffsetMs].
  ///
  /// With no row yet, a placeholder is inserted: source 'none' with
  /// fetched_at 0 reads as an expired negative cache, so the lyrics are still
  /// looked up again. Setting 0 on such a placeholder deletes it.
  Future<void> setOffsetMs(String trackId, int ms) async {
    final value = ms.clamp(-maxOffsetMs, maxOffsetMs);
    await repo.database.transaction((txn) async {
      final rows = await txn.query(
        'lyrics',
        columns: ['source', 'fetched_at'],
        where: 'track_id = ?',
        whereArgs: [trackId],
        limit: 1,
      );
      if (rows.isEmpty) {
        if (value == 0) return;
        await txn.insert('lyrics', {
          'track_id': trackId,
          'source': 'none',
          'fetched_at': 0,
          'offset_ms': value,
        });
        return;
      }
      final placeholder =
          rows.first['source'] == 'none' && rows.first['fetched_at'] == 0;
      if (value == 0 && placeholder) {
        await txn.delete('lyrics', where: 'track_id = ?', whereArgs: [trackId]);
        return;
      }
      await txn.update(
        'lyrics',
        {'offset_ms': value},
        where: 'track_id = ?',
        whereArgs: [trackId],
      );
    });
  }

  Future<void> delete(String trackId) async {
    await repo.database.delete(
      'lyrics',
      where: 'track_id = ?',
      whereArgs: [trackId],
    );
  }
}
