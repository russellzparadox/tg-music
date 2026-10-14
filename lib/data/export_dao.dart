import 'library_repository.dart';

/// Records which tracks were copied to the phone's Music folder (feature A),
/// wrapping [LibraryRepository.database].
class ExportDao {
  ExportDao(this.repo);
  final LibraryRepository repo;

  /// Map of track id to exported uri, for the ids that were exported.
  Future<Map<String, String>> exportedUris(Iterable<String> trackIds) async =>
      {};
  Future<void> put(String trackId, String uri, String relativePath) async {}
  Future<bool> isExported(String trackId) async => false;
}
