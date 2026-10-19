import '../auth/yt_session.dart';
import '../models.dart';
import '../stream_resolver.dart';
import 'innertube_client.dart';
import 'parsers/account_parser.dart';
import 'parsers/browse_parser.dart';
import 'parsers/next_parser.dart';
import 'parsers/player_parser.dart';
import 'parsers/search_parser.dart';

/// Search filters, as the `params` strings ytmusicapi sends.
enum YtSearchFilter {
  all(null),
  songs('EgWKAQIIAWoMEA4QChADEAQQCRAF'),
  albums('EgWKAQIYAWoMEA4QChADEAQQCRAF'),
  artists('EgWKAQIgAWoMEA4QChADEAQQCRAF'),
  playlists('EgeKAQQoADgBagwQDhAKEAMQBBAJEAU=');

  const YtSearchFilter(this.params);

  /// The `params` value, or null for an unfiltered search.
  final String? params;
}

/// The InnerTube endpoints the app uses, each with its parser.
///
/// Methods throw [YtException] (friendly text) when the network or the server
/// fails. Parsing never throws: an unreadable answer gives an empty result.
/// [player] is the exception: it returns a [YtPlayerResult] for every answer it
/// gets, and throws only when no client answered at all.
class YtMusicApi implements YtPlayerSource {
  YtMusicApi({InnertubeClient? client}) : _client = client ?? InnertubeClient();

  final InnertubeClient _client;

  /// Player clients in the order they are tried. ANDROID_VR first, since its
  /// URLs are usually unciphered.
  static const List<YtClientConfig> playerClients = [
    YtClients.androidVr,
    YtClients.ios,
  ];

  static final _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

  /// Songs, albums, artists and playlists for [query], filtered by [filter].
  Future<YtSearchResult> search(
    String query, {
    YtSearchFilter filter = YtSearchFilter.all,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return YtSearchResult.empty;
    final json = await _client.post('search', {
      'query': q,
      if (filter.params != null) 'params': filter.params,
    });
    return parseSearch(json);
  }

  /// Completions for a partial query. Empty for an empty query.
  Future<List<String>> searchSuggestions(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final json = await _client.post('music/get_search_suggestions', {
      'input': q,
    });
    return parseSearchSuggestions(json);
  }

  /// Up next / radio for [videoId]. The default [playlistId] is the radio
  /// playlist (`RDAMVM` + videoId). Continue with [nextContinuation].
  Future<YtRadio> next(String videoId, {String? playlistId}) async {
    _checkVideoId(videoId);
    final json = await _client.post('next', {
      'videoId': videoId,
      'playlistId': playlistId ?? 'RDAMVM$videoId',
      'isAudioOnly': true,
    });
    return parseNext(json);
  }

  /// The songs after an earlier [YtRadio] page, from its `continuation`.
  Future<YtRadio> nextContinuation(String continuation) async {
    _checkBrowseId(continuation);
    final json = await _client.post('next', {'continuation': continuation});
    return parseNext(json);
  }

  /// The home feed.
  Future<YtHomeFeed> browseHome() async {
    final json = await _client.post('browse', {'browseId': 'FEmusic_home'});
    return parseHome(json);
  }

  /// An album page. [browseId] is `MPREb_...` (or `OLAK5uy_...`).
  Future<YtAlbumPage> browseAlbum(String browseId) async {
    _checkBrowseId(browseId);
    final json = await _client.post('browse', {'browseId': browseId});
    return parseAlbumPage(json, browseId: browseId);
  }

  /// An artist page. [browseId] is `UC...`.
  Future<YtArtistPage> browseArtist(String browseId) async {
    _checkBrowseId(browseId);
    final json = await _client.post('browse', {'browseId': browseId});
    return parseArtistPage(json, browseId: browseId);
  }

  /// A playlist page. [playlistId] may include the `VL` prefix or not.
  Future<YtPlaylistPage> browsePlaylist(String playlistId) async {
    final id = playlistId.startsWith('VL')
        ? playlistId.substring(2)
        : playlistId;
    _checkBrowseId(id);
    final json = await _client.post('browse', {'browseId': 'VL$id'});
    return parsePlaylistPage(json, playlistId: id);
  }

  /// The next songs of a playlist, from [YtPlaylistPage.continuation].
  Future<YtSongsPage> browsePlaylistContinuation(String continuation) async {
    _checkBrowseId(continuation);
    final json = await _client.post('browse', {'continuation': continuation});
    return parsePlaylistContinuation(json);
  }

  /// The audio stream for [videoId], from ANDROID_VR, then IOS.
  ///
  /// Returns [YtStreamInfo] for the first direct URL. Returns [YtNeedsDecipher]
  /// when audio formats came back ciphered and no client gave a direct URL.
  /// Returns [YtUnavailable] otherwise. Throws [YtException] only when every
  /// client failed on the network or the server.
  @override
  Future<YtPlayerResult> player(String videoId) async {
    _checkVideoId(videoId);
    YtNeedsDecipher? cipher;
    YtUnavailable? unavailable;
    YtException? lastError;

    for (final client in playerClients) {
      try {
        final json = await _client.post('player', {
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'playbackContext': {
            'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
          },
        }, client: client);
        final result = parsePlayerResponse(json, clientName: client.name);
        if (result is YtStreamInfo) return result;
        if (result is YtNeedsDecipher) {
          cipher ??= result;
        } else if (result is YtUnavailable) {
          unavailable ??= result;
        }
      } on YtException catch (e) {
        lastError = e;
      }
    }

    if (cipher != null) return cipher;
    if (unavailable != null) return unavailable;
    throw lastError ?? const YtException(YtMessages.offline, network: true);
  }

  /// True when the client has a stored sign-in to send.
  bool get signedIn => _client.auth?.credentials != null;

  /// The signed-in account (name, handle, avatar). Null when the answer has no
  /// account header.
  Future<YtAccount?> accountMenu() async {
    _requireSignIn();
    final json = await _client.post('account/account_menu', {});
    return parseAccountMenu(json);
  }

  /// Liked songs, first page (`FEmusic_liked_videos`). Needs a sign-in.
  Future<YtSongsPage> likedSongs() async {
    _requireSignIn();
    final json = await _client.post('browse', {
      'browseId': 'FEmusic_liked_videos',
    });
    return parseSongsPage(json);
  }

  /// The next page of liked songs or history, from [YtSongsPage.continuation].
  Future<YtSongsPage> songsContinuation(String continuation) async {
    _requireSignIn();
    _checkBrowseId(continuation);
    final json = await _client.post('browse', {'continuation': continuation});
    return parsePlaylistContinuation(json);
  }

  /// Library playlists (`FEmusic_liked_playlists`). Needs a sign-in.
  Future<List<YtPlaylist>> likedPlaylists() async {
    _requireSignIn();
    final json = await _client.post('browse', {
      'browseId': 'FEmusic_liked_playlists',
    });
    return parseLibraryPlaylists(json);
  }

  /// Listening history, first page (`FEmusic_history`). Needs a sign-in.
  Future<YtSongsPage> history() async {
    _requireSignIn();
    final json = await _client.post('browse', {'browseId': 'FEmusic_history'});
    return parseSongsPage(json);
  }

  /// Likes [videoId] on YouTube Music (`like/like`), or removes the like
  /// (`like/removelike`). Needs a sign-in. Throws [YtException] on failure.
  Future<void> setLiked(String videoId, {required bool liked}) async {
    _requireSignIn();
    _checkVideoId(videoId);
    await _client.post(liked ? 'like/like' : 'like/removelike', {
      'target': {'videoId': videoId},
    });
  }

  /// Releases the HTTP client if this instance created it.
  void close() => _client.close();

  void _requireSignIn() {
    if (!signedIn) throw const YtException(YtMessages.signInNeeded);
  }

  static void _checkVideoId(String videoId) {
    if (!_videoIdPattern.hasMatch(videoId)) {
      throw ArgumentError.value(videoId, 'videoId', 'not an 11-character id');
    }
  }

  static void _checkBrowseId(String id) {
    if (id.trim().isEmpty) {
      throw ArgumentError.value(id, 'browseId', 'must not be empty');
    }
  }
}
