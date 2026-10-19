import 'package:sqflite/sqflite.dart';

import '../youtube/cache/yt_cache_store.dart';

/// The YouTube Music offline cache: one row per page key (see
/// [YtCacheStore]). Schema v13, table `yt_cache`.
class YtCacheDao implements YtCacheStore {
  YtCacheDao(this._db);

  final DatabaseExecutor _db;

  @override
  Future<YtCacheEntry?> read(String key) async {
    final rows = await _db.query(
      'yt_cache',
      columns: ['json', 'updated_at'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final json = rows.first['json'] as String?;
    final at = rows.first['updated_at'] as int?;
    if (json == null || at == null) return null;
    return YtCacheEntry(
      json: json,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }

  @override
  Future<void> write(String key, String json) async {
    await _db.insert(
      'yt_cache',
      {
        'key': key,
        'json': json,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> delete(Iterable<String> keys) async {
    for (final key in keys) {
      await _db.delete('yt_cache', where: 'key = ?', whereArgs: [key]);
    }
  }
}
