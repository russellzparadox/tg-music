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

  Future<LyricsRow?> get(String trackId) async => null;
  Future<void> put(LyricsRow row) async {}
  Future<void> delete(String trackId) async {}
}
