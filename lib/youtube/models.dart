/// Plain data returned by the YouTube Music client layer (lib/youtube/).
///
/// Nothing here knows about the library, the player or the database. The app
/// maps these into its own Track objects in a later step.
library;

/// A name with an optional InnerTube browse id (artist `UC...`, album
/// `MPREb_...`). [browseId] is null when the page only showed plain text.
class YtRef {
  const YtRef({required this.name, this.browseId});

  final String name;
  final String? browseId;

  @override
  bool operator ==(Object other) =>
      other is YtRef && other.name == name && other.browseId == browseId;

  @override
  int get hashCode => Object.hash(name, browseId);

  @override
  String toString() => 'YtRef($name, $browseId)';
}

/// Common base of everything a shelf or search can list.
sealed class YtItem {
  const YtItem();
}

/// A song. [videoId] is the 11-character id used by watch and player calls.
class YtSong extends YtItem {
  const YtSong({
    required this.videoId,
    required this.title,
    this.artists = const [],
    this.album,
    this.durationMs,
    this.thumbnail,
    this.explicit = false,
  });

  final String videoId;
  final String title;
  final List<YtRef> artists;
  final YtRef? album;
  final int? durationMs;

  /// The largest thumbnail offered, or null.
  final String? thumbnail;
  final bool explicit;

  /// Artists joined with ", ", or empty when unknown.
  String get artistLine => artists.map((a) => a.name).join(', ');

  @override
  String toString() => 'YtSong($videoId, $title)';
}

class YtAlbum extends YtItem {
  const YtAlbum({
    required this.browseId,
    required this.title,
    this.artists = const [],
    this.year,
    this.thumbnail,
  });

  /// Album browse id, e.g. `MPREb_...`.
  final String browseId;
  final String title;
  final List<YtRef> artists;
  final String? year;
  final String? thumbnail;

  @override
  String toString() => 'YtAlbum($browseId, $title)';
}

class YtArtist extends YtItem {
  const YtArtist({
    required this.browseId,
    required this.name,
    this.subtitle,
    this.thumbnail,
  });

  /// Channel id, e.g. `UC...`.
  final String browseId;
  final String name;

  /// Whatever the page showed under the name (e.g. subscriber count).
  final String? subtitle;
  final String? thumbnail;

  @override
  String toString() => 'YtArtist($browseId, $name)';
}

class YtPlaylist extends YtItem {
  const YtPlaylist({
    required this.playlistId,
    required this.title,
    this.author,
    this.songCount,
    this.thumbnail,
  });

  /// Playlist id without the `VL` browse prefix, e.g. `PL...`, `RDCLAK...`.
  final String playlistId;
  final String title;
  final String? author;
  final int? songCount;
  final String? thumbnail;

  /// The browse id to pass to a browse call (`VL` + [playlistId]).
  String get browseId => 'VL$playlistId';

  @override
  String toString() => 'YtPlaylist($playlistId, $title)';
}

/// A titled row of items, as on the home feed or an artist page.
class YtShelf {
  const YtShelf({required this.title, this.items = const []});

  final String title;
  final List<YtItem> items;
}

/// Search results split by type. Each list may be empty.
class YtSearchResult {
  const YtSearchResult({
    this.songs = const [],
    this.albums = const [],
    this.artists = const [],
    this.playlists = const [],
  });

  static const empty = YtSearchResult();

  final List<YtSong> songs;
  final List<YtAlbum> albums;
  final List<YtArtist> artists;
  final List<YtPlaylist> playlists;

  bool get isEmpty =>
      songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty;
}

/// "Up next" / radio queue. [continuation] is passed to
/// `YtMusicApi.nextContinuation` for more songs, or null at the end.
class YtRadio {
  const YtRadio({this.songs = const [], this.continuation});

  static const empty = YtRadio();

  final List<YtSong> songs;
  final String? continuation;
}

/// The home feed (`FEmusic_home`).
class YtHomeFeed {
  const YtHomeFeed({this.shelves = const []});

  static const empty = YtHomeFeed();

  final List<YtShelf> shelves;
}

class YtAlbumPage {
  const YtAlbumPage({required this.album, this.songs = const []});

  final YtAlbum album;
  final List<YtSong> songs;
}

class YtArtistPage {
  const YtArtistPage({required this.artist, this.shelves = const []});

  final YtArtist artist;

  /// Top songs, albums, singles, and so on, in page order.
  final List<YtShelf> shelves;
}

class YtPlaylistPage {
  const YtPlaylistPage({
    required this.playlist,
    this.songs = const [],
    this.continuation,
  });

  final YtPlaylist playlist;
  final List<YtSong> songs;

  /// Pass to `YtMusicApi.browsePlaylistContinuation` for the next songs.
  final String? continuation;
}

/// A page of songs without playlist metadata (playlist continuations).
class YtSongsPage {
  const YtSongsPage({this.songs = const [], this.continuation});

  static const empty = YtSongsPage();

  final List<YtSong> songs;
  final String? continuation;
}

// ---------------------------------------------------------------------------
// Player (stream URLs)
// ---------------------------------------------------------------------------

/// One audio-only adaptive format from `streamingData.adaptiveFormats`.
class YtAudioFormat {
  const YtAudioFormat({
    required this.itag,
    required this.mimeType,
    this.bitrate,
    this.contentLength,
    this.approxDurationMs,
    this.url,
    this.expiresAt,
  });

  final int itag;

  /// Full mime type, e.g. `audio/webm; codecs="opus"`.
  final String mimeType;
  final int? bitrate;
  final int? contentLength;
  final int? approxDurationMs;

  /// Direct, unciphered URL. Null when the format needs deciphering.
  final String? url;

  /// From the URL's `expire` parameter, or null when the URL has none.
  final DateTime? expiresAt;

  /// The codec from [mimeType], e.g. `opus` or `mp4a.40.2`; empty if absent.
  String get codec {
    final match = RegExp(r'codecs="([^"]+)"').firstMatch(mimeType);
    return match?.group(1) ?? '';
  }

  /// `webm` for WebM/Opus formats, otherwise `m4a` (MP4 audio).
  String get container => mimeType.startsWith('audio/webm') ? 'webm' : 'm4a';
}

/// Outcome of `YtMusicApi.player`. Exactly one of the subclasses.
sealed class YtPlayerResult {
  const YtPlayerResult();
}

/// A direct audio URL that the app can play as is.
class YtStreamInfo extends YtPlayerResult {
  const YtStreamInfo({required this.format, required this.clientName});

  final YtAudioFormat format;

  /// InnerTube client that answered, e.g. `ANDROID_VR` or `IOS`.
  final String clientName;
}

/// The clients only returned ciphered audio URLs. The stream resolver then
/// falls back to a deciphering library.
class YtNeedsDecipher extends YtPlayerResult {
  const YtNeedsDecipher({required this.clientName, this.itags = const []});

  final String clientName;

  /// Audio itags that came back ciphered (for logs).
  final List<int> itags;
}

/// No playable audio. [reason] is friendly text for the user; [retryable] says
/// whether trying again later might help.
class YtUnavailable extends YtPlayerResult {
  const YtUnavailable({required this.reason, this.retryable = false});

  final String reason;
  final bool retryable;
}
