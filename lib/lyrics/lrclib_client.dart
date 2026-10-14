import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/diagnostics.dart';
import '../core/models/track.dart';

/// What LRCLIB knows about one track. Text fields are null when empty.
class LrclibResult {
  const LrclibResult({
    this.syncedLrc,
    this.plainLyrics,
    this.instrumental = false,
    this.duration,
  });

  factory LrclibResult.fromJson(Map<String, Object?> json) => LrclibResult(
        syncedLrc: _nonEmpty(json['syncedLrc']),
        plainLyrics: _nonEmpty(json['plainLyrics']),
        instrumental: json['instrumental'] == true,
        duration: (json['duration'] as num?)?.toDouble(),
      );

  final String? syncedLrc;
  final String? plainLyrics;
  final bool instrumental;

  /// Seconds, as LRCLIB reports them.
  final double? duration;
}

/// One HTTP answer: only the status and the body are needed.
class LrclibHttpResponse {
  const LrclibHttpResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

/// Performs a GET. Injected in tests so nothing touches the network.
typedef LrclibFetcher = Future<LrclibHttpResponse> Function(Uri uri);

/// LRCLIB was unreachable, timed out, answered 5xx or sent something we
/// cannot read. Callers must not treat this as "no lyrics" and must not cache
/// it as a miss.
class LrclibUnavailableException implements Exception {
  const LrclibUnavailableException(this.cause);
  final Object cause;

  @override
  String toString() => 'LrclibUnavailableException: $cause';
}

/// Looks up synced or plain lyrics on LRCLIB (https://lrclib.net), a free
/// public service that needs no key. Wave 2 feature E.
class LrclibClient {
  LrclibClient({
    LrclibFetcher? fetcher,
    this.retryDelay = const Duration(milliseconds: 400),
  }) : _fetch = fetcher ?? _httpGet;

  static const String userAgent =
      'TG Music (github.com/russellzparadox/tg-music)';

  /// Per request, covering the connection and the body.
  static const Duration requestTimeout = Duration(seconds: 12);

  /// A search hit must be this close in length to be the same recording.
  static const double durationToleranceSeconds = 3;

  final LrclibFetcher _fetch;
  final Duration retryDelay;

  /// Exact match first (`/api/get`), then search (`/api/search`) when that
  /// answers 404 or cannot be tried. Returns null when nothing matches.
  /// Throws [LrclibUnavailableException] on network trouble.
  Future<LrclibResult?> fetch(Track track) async {
    final q = LrclibQuery.fromTrack(track);

    // /api/get requires an artist, so an unknown artist goes straight to
    // search.
    if (q.artist != null) {
      final exact = await _get(
        Uri.https('lrclib.net', '/api/get', {
          'artist_name': q.artist!,
          'track_name': q.title,
          if (q.album != null) 'album_name': q.album!,
          if (q.durationSeconds != null) 'duration': '${q.durationSeconds}',
        }),
      );
      if (exact.statusCode == 200) {
        return LrclibResult.fromJson(_decodeObject(exact.body));
      }
      if (exact.statusCode != 404) {
        throw LrclibUnavailableException('GET /api/get: ${exact.statusCode}');
      }
    }

    final search = await _get(
      Uri.https('lrclib.net', '/api/search', {
        'track_name': q.title,
        if (q.artist != null) 'artist_name': q.artist!,
      }),
    );
    // A 404 on search means no match, like on /api/get.
    if (search.statusCode == 404) return null;
    if (search.statusCode != 200) {
      throw LrclibUnavailableException('GET /api/search: ${search.statusCode}');
    }
    final results = _decodeList(search.body)
        .map((j) => LrclibResult.fromJson(j))
        .toList();
    return pickSearchResult(results, track.duration);
  }

  /// Keeps hits within [durationToleranceSeconds] of the track length (all
  /// hits when the length is unknown), then prefers one with synced lyrics.
  /// Returns null when no hit is close enough.
  static LrclibResult? pickSearchResult(
    List<LrclibResult> results,
    Duration trackDuration,
  ) {
    final known = trackDuration > Duration.zero;
    final seconds = trackDuration.inMilliseconds / 1000;
    final close = known
        ? results
            .where((r) =>
                r.duration != null &&
                (r.duration! - seconds).abs() <= durationToleranceSeconds)
            .toList()
        : results;
    if (close.isEmpty) return null;
    for (final r in close) {
      if (r.syncedLrc != null) return r;
    }
    return close.first;
  }

  /// One retry on a socket error or a 5xx, then give up.
  Future<LrclibHttpResponse> _get(Uri uri) async {
    for (var attempt = 0;; attempt++) {
      try {
        final res = await _fetch(uri).timeout(requestTimeout);
        if (res.statusCode >= 500 && attempt == 0) {
          await Future<void>.delayed(retryDelay);
          continue;
        }
        if (res.statusCode >= 500) {
          throw LrclibUnavailableException('HTTP ${res.statusCode}');
        }
        return res;
      } on SocketException catch (e) {
        if (attempt == 0) {
          await Future<void>.delayed(retryDelay);
          continue;
        }
        throw LrclibUnavailableException(e);
      } on LrclibUnavailableException {
        rethrow;
      } catch (e) {
        // Timeouts, TLS and HTTP protocol errors: no retry, but not a miss.
        Diagnostics.log('lyrics', 'LRCLIB request failed: $e');
        throw LrclibUnavailableException(e);
      }
    }
  }

  static Map<String, Object?> _decodeObject(String body) {
    try {
      final v = jsonDecode(body);
      if (v is Map<String, Object?>) return v;
    } on FormatException {
      // Fall through to the typed error below.
    }
    throw const LrclibUnavailableException('unreadable response');
  }

  static List<Map<String, Object?>> _decodeList(String body) {
    try {
      final v = jsonDecode(body);
      if (v is List) {
        return [
          for (final e in v)
            if (e is Map<String, Object?>) e,
        ];
      }
    } on FormatException {
      // Fall through to the typed error below.
    }
    throw const LrclibUnavailableException('unreadable response');
  }

  static Future<LrclibHttpResponse> _httpGet(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = userAgent;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      return LrclibHttpResponse(response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }
}

/// The title, artist, album and length sent to LRCLIB, cleaned of file
/// suffixes and upload noise. Pure, so it is easy to test.
class LrclibQuery {
  const LrclibQuery({
    required this.title,
    this.artist,
    this.album,
    this.durationSeconds,
  });

  final String title;

  /// Null when unknown (the search then runs without an artist).
  final String? artist;

  /// Null when unknown.
  final String? album;

  /// Whole seconds; null when the track length is unknown.
  final int? durationSeconds;

  factory LrclibQuery.fromTrack(Track track) {
    var title = cleanText(track.title);
    var artist = _knownArtist(track.artist);
    if (artist == null) {
      final parsed = splitArtistTitle(title) ??
          splitArtistTitle(cleanText(_stem(track.fileName)));
      if (parsed != null) {
        artist = parsed.$1;
        title = parsed.$2;
      }
    }
    if (title.isEmpty) title = cleanText(_stem(track.fileName));

    final album = track.album == Track.unknownAlbum ||
            track.album.trim().isEmpty
        ? null
        : cleanText(track.album);
    final seconds = (track.duration.inMilliseconds / 1000).round();
    return LrclibQuery(
      title: title,
      artist: artist,
      album: album,
      durationSeconds: seconds > 0 ? seconds : null,
    );
  }

  static final RegExp _extension = RegExp(
    r'\.(mp3|m4a|m4b|aac|flac|ogg|oga|opus|wav|wma|alac|aiff?)$',
    caseSensitive: false,
  );

  /// Bracketed groups that name upload noise, such as "(Official Video)",
  /// "[HD]" or "(Lyrics)". Other brackets, like "(feat. X)", are kept.
  static final RegExp _noise = RegExp(
    r'\s*[\(\[][^\)\]]*\b(official|video|lyrics?|audio|hd|hq|4k|remaster(ed)?|visuali[sz]er|explicit|music video|mv)\b[^\)\]]*[\)\]]',
    caseSensitive: false,
  );

  static final RegExp _separator = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$');

  /// Strips a file suffix and upload noise, and collapses whitespace.
  static String cleanText(String raw) => raw
      .replaceFirst(_extension, '')
      .replaceAll(_noise, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// "Artist - Title" becomes (artist, title); null when there is no separator.
  static (String, String)? splitArtistTitle(String raw) {
    final m = _separator.firstMatch(raw);
    if (m == null) return null;
    final artist = m.group(1)!.trim();
    final title = m.group(2)!.trim();
    if (artist.isEmpty || title.isEmpty) return null;
    return (artist, title);
  }

  static String? _knownArtist(String artist) {
    final a = artist.trim();
    if (a.isEmpty || a == Track.unknownArtist) return null;
    return cleanText(a);
  }

  static String _stem(String fileName) {
    final slash = fileName.lastIndexOf(RegExp(r'[/\\]'));
    return slash < 0 ? fileName : fileName.substring(slash + 1);
  }
}

String? _nonEmpty(Object? v) {
  if (v is! String) return null;
  return v.trim().isEmpty ? null : v;
}
