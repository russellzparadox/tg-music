/// Sort keys offered in the library UI.
enum TrackSort { title, artist, album, genre, year, duration, dateAdded, playCount }

/// Which column a category view groups by.
enum GroupField { artist, album, genre, year, chat }

/// Sorting and filtering for a list of tracks. All filters are ANDed.
class LibraryQuery {
  final TrackSort sort;
  final bool descending;
  final String? search; // matches title, artist, album
  final String? artist;
  final String? album;
  final String? genre;
  final int? year;
  /// Single source chat (kept for group views). Combined with [chatIds].
  final int? chatId;

  /// Source chats to include; empty means no chat filter.
  final Set<int> chatIds;
  final bool favoritesOnly;

  /// Only songs that play with no network (see
  /// LibraryRepository.playableOfflineSql). [cachedYoutubeIds] are the video
  /// ids of the YouTube songs whose stream is cached on the phone.
  final bool downloadedOnly;
  final Set<String> cachedYoutubeIds;

  const LibraryQuery({
    this.sort = TrackSort.title,
    this.descending = false,
    this.search,
    this.artist,
    this.album,
    this.genre,
    this.year,
    this.chatId,
    this.chatIds = const {},
    this.favoritesOnly = false,
    this.downloadedOnly = false,
    this.cachedYoutubeIds = const {},
  });

  LibraryQuery copyWith({
    TrackSort? sort,
    bool? descending,
    String? Function()? search,
    String? Function()? artist,
    String? Function()? album,
    String? Function()? genre,
    int? Function()? year,
    int? Function()? chatId,
    Set<int>? chatIds,
    bool? favoritesOnly,
    bool? downloadedOnly,
    Set<String>? cachedYoutubeIds,
  }) =>
      LibraryQuery(
        sort: sort ?? this.sort,
        descending: descending ?? this.descending,
        search: search != null ? search() : this.search,
        artist: artist != null ? artist() : this.artist,
        album: album != null ? album() : this.album,
        genre: genre != null ? genre() : this.genre,
        year: year != null ? year() : this.year,
        chatId: chatId != null ? chatId() : this.chatId,
        chatIds: chatIds ?? this.chatIds,
        favoritesOnly: favoritesOnly ?? this.favoritesOnly,
        downloadedOnly: downloadedOnly ?? this.downloadedOnly,
        cachedYoutubeIds: cachedYoutubeIds ?? this.cachedYoutubeIds,
      );

  @override
  bool operator ==(Object other) =>
      other is LibraryQuery &&
      other.sort == sort &&
      other.descending == descending &&
      other.search == search &&
      other.artist == artist &&
      other.album == album &&
      other.genre == genre &&
      other.year == year &&
      other.chatId == chatId &&
      other.chatIds.length == chatIds.length &&
      other.chatIds.containsAll(chatIds) &&
      other.favoritesOnly == favoritesOnly &&
      other.downloadedOnly == downloadedOnly &&
      other.cachedYoutubeIds.length == cachedYoutubeIds.length &&
      other.cachedYoutubeIds.containsAll(cachedYoutubeIds);

  @override
  int get hashCode => Object.hash(sort, descending, search, artist, album, genre,
      year, chatId, Object.hashAllUnordered(chatIds), favoritesOnly,
      downloadedOnly, Object.hashAllUnordered(cachedYoutubeIds));
}

/// One row in an Artists / Albums / Genres / Years view.
class LibraryGroup {
  final GroupField field;
  final String key; // the value grouped on (artist name, album, genre, year as string, chat id as string)
  final String label; // display text
  final String? subtitle; // e.g. album artist
  final int trackCount;
  final Duration totalDuration;
  final String? coverPath; // first available cover in the group

  const LibraryGroup({
    required this.field,
    required this.key,
    required this.label,
    this.subtitle,
    required this.trackCount,
    required this.totalDuration,
    this.coverPath,
  });
}
