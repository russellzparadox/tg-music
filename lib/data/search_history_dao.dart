import 'library_repository.dart';

// Skeleton (P0a). Package F replaces the bodies.

class SearchHistoryDao {
  SearchHistoryDao(this.repo);
  final LibraryRepository repo;

  /// Newest first.
  Future<List<String>> recent({int limit = 8}) async => const [];

  /// Trims; ignores < 2 chars; upserts used_at; keeps the newest 30.
  Future<void> record(String query) async {}
  Future<void> remove(String query) async {}
  Future<void> clear() async {}
}
