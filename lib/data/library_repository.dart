import '../core/models/library_query.dart';
import '../core/models/tg_chat.dart';
import '../core/models/track.dart';

/// Local SQLite store (sqflite) for the music library and picked source chats.
///
/// Tables:
///  - tracks: one row per [Track] (see Track.toMap for columns), PK id.
///    Indexes on artist, album, genre, chat_id, remote_unique_id.
///  - source_chats: chat_id PK, title, last_synced (ms, nullable).
///  - playlists / playlist_tracks are a later phase; not needed now.
class LibraryRepository {
  /// Opens (and creates/migrates) the database at the default sqflite path.
  /// Pass [path] in tests (e.g. inMemoryDatabasePath with sqflite_common_ffi).
  static Future<LibraryRepository> open({String? path}) =>
      throw UnimplementedError();

  /// Emits whenever tracks or source chats change, so UI lists can refresh.
  Stream<void> get changes => throw UnimplementedError();

  // ---- tracks ----

  /// Inserts new tracks; for existing ids keeps local_path, cover_path,
  /// tags_read, play_count, last_played, favorite and any tag-derived fields
  /// when tags_read is already 1. Returns number of newly inserted rows.
  Future<int> upsertTracks(List<Track> tracks) => throw UnimplementedError();

  Future<void> updateTrack(Track track) => throw UnimplementedError();

  Future<Track?> trackById(String id) => throw UnimplementedError();

  /// Sorted + filtered tracks. Sorting is case-insensitive; ties broken by
  /// artist, album, track_number, title.
  Future<List<Track>> tracks(LibraryQuery query) => throw UnimplementedError();

  /// Groups for Artists / Albums / Genres / Years / Chats views, sorted by
  /// label (case-insensitive). [search] filters group labels.
  Future<List<LibraryGroup>> groups(GroupField field, {String? search}) =>
      throw UnimplementedError();

  Future<void> markPlayed(String trackId) => throw UnimplementedError();

  Future<void> setFavorite(String trackId, bool favorite) =>
      throw UnimplementedError();

  /// Tracks whose file tags have not been read yet but are downloaded.
  Future<List<Track>> tracksNeedingTags() => throw UnimplementedError();

  // ---- source chats ----

  Future<List<SourceChat>> sourceChats() => throw UnimplementedError();

  Future<void> addSourceChat(int chatId, String title) =>
      throw UnimplementedError();

  /// Removes the chat and all of its tracks.
  Future<void> removeSourceChat(int chatId) => throw UnimplementedError();

  Future<void> setLastSynced(int chatId, DateTime when) =>
      throw UnimplementedError();

  Future<void> close() => throw UnimplementedError();
}
