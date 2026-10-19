/// The offline cache of YouTube Music pages, as JSON strings by key. The app
/// keeps it in the library database (YtCacheDao); tests use a memory fake.
abstract interface class YtCacheStore {
  Future<YtCacheEntry?> read(String key);
  Future<void> write(String key, String json);
  Future<void> delete(Iterable<String> keys);
}

/// One cached page: its JSON and when it was saved.
class YtCacheEntry {
  const YtCacheEntry({required this.json, required this.updatedAt});

  final String json;
  final DateTime updatedAt;
}

/// Keys of the cached pages. Home and library keys depend on the sign-in, so
/// an anonymous feed never shows a signed-in one.
abstract final class YtCacheKeys {
  static String home({required bool signedIn}) =>
      signedIn ? 'home:auth' : 'home:anon';
  static const account = 'account';
  static const likedSongs = 'library:liked';
  static const libraryPlaylists = 'library:playlists';
  static const history = 'library:history';

  /// Every key that belongs to the signed-in account (cleared on sign-out).
  static const accountKeys = [
    'home:auth',
    account,
    likedSongs,
    libraryPlaylists,
    history,
  ];
}
