import 'package:sqflite/sqflite.dart';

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
  });

  final String trackId;
  final String source;
  final String? syncedLrc;
  final String? plain;
  final bool instrumental;
  final DateTime fetchedAt;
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
    );
  }

  /// Replaces any existing row for the track.
  Future<void> put(LyricsRow row) async {
    await repo.database.insert(
      'lyrics',
      {
        'track_id': row.trackId,
        'source': row.source,
        'synced_lrc': row.syncedLrc,
        'plain': row.plain,
        'instrumental': row.instrumental ? 1 : 0,
        'fetched_at': row.fetchedAt.millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> delete(String trackId) async {
    await repo.database.delete(
      'lyrics',
      where: 'track_id = ?',
      whereArgs: [trackId],
    );
  }
}
