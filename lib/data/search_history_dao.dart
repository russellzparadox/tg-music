import 'library_repository.dart';

/// Recent song searches (table `search_history`, schema v3). Queries are
/// unique case-insensitively; the latest casing wins.
class SearchHistoryDao {
  SearchHistoryDao(this.repo, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final LibraryRepository repo;
  final DateTime Function() _now;

  /// How many searches are kept at most.
  static const int maxEntries = 30;

  /// Shorter queries are noise (a stray letter), so they are not remembered.
  static const int minLength = 2;

  /// Newest first. Equal timestamps fall back to insertion order.
  Future<List<String>> recent({int limit = 8}) async {
    final rows = await repo.database.query(
      'search_history',
      columns: ['query'],
      orderBy: 'used_at DESC, rowid DESC',
      limit: limit,
    );
    return [for (final r in rows) r['query'] as String];
  }

  /// Trims; ignores < 2 chars; upserts used_at; keeps the newest 30.
  Future<void> record(String query) async {
    final q = query.trim();
    if (q.length < minLength) return;
    final usedAt = _now().millisecondsSinceEpoch;
    await repo.database.transaction((txn) async {
      // Replace any row equal ignoring case so the latest casing is stored.
      await txn.delete(
        'search_history',
        where: 'lower(query) = lower(?)',
        whereArgs: [q],
      );
      await txn.insert('search_history', {'query': q, 'used_at': usedAt});
      await txn.rawDelete(
        '''
        DELETE FROM search_history WHERE rowid NOT IN (
          SELECT rowid FROM search_history
          ORDER BY used_at DESC, rowid DESC LIMIT ?
        )
      ''',
        [maxEntries],
      );
    });
  }

  /// Removes [query], ignoring case.
  Future<void> remove(String query) async {
    await repo.database.delete(
      'search_history',
      where: 'lower(query) = lower(?)',
      whereArgs: [query.trim()],
    );
  }

  Future<void> clear() async {
    await repo.database.delete('search_history');
  }
}
