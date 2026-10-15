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
    this.artistName,
  });

  factory LrclibResult.fromJson(Map<String, Object?> json) => LrclibResult(
        // LRCLIB names the field syncedLyrics.
        syncedLrc: _nonEmpty(json['syncedLyrics'] ?? json['syncedLrc']),
        plainLyrics: _nonEmpty(json['plainLyrics']),
        instrumental: json['instrumental'] == true,
        duration: (json['duration'] as num?)?.toDouble(),
        artistName: json['artistName'] is String
            ? json['artistName'] as String
            : null,
      );

  final String? syncedLrc;
  final String? plainLyrics;
  final bool instrumental;

  /// Seconds, as LRCLIB reports them.
  final double? duration;

  /// The artist LRCLIB filed the recording under (search results only).
  final String? artistName;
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

  /// Tries the cleaned tags first, then simpler spellings of the same song
  /// (first artist only, no "feat." part, artist/title parsed from the file
  /// name). Each spelling goes to `/api/get`, which needs an artist, then to
  /// `/api/search`. Returns null when nothing matches. Throws
  /// [LrclibUnavailableException] on network trouble.
  Future<LrclibResult?> fetch(Track track) async {
    final attempts = LrclibQuery.attemptsFor(track);

    // Exact lookups first: they are cheap and precise.
    for (var i = 0; i < attempts.length; i++) {
      final q = attempts[i];
      if (q.artist == null) continue;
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

    // Then search, which is fuzzier. A hit must match the track length (or,
    // with no length, the artist).
    final seen = <String>{};
    for (final q in attempts) {
      final params = {
        'track_name': q.title,
        if (q.artist != null) 'artist_name': q.artist!,
      };
      if (!seen.add('${q.title}|${q.artist}')) continue;
      final search = await _get(Uri.https('lrclib.net', '/api/search', params));
      // A 404 on search means no match, like on /api/get.
      if (search.statusCode == 404) continue;
      if (search.statusCode != 200) {
        throw LrclibUnavailableException(
            'GET /api/search: ${search.statusCode}');
      }
      final results = _decodeList(search.body)
          .map((j) => LrclibResult.fromJson(j))
          .toList();
      final hit = pickSearchResult(results, track.duration, artist: q.artist);
      if (hit != null) return hit;
    }
    // Last resort: title only, still guarded by length.
    if (track.duration > Duration.zero && attempts.isNotEmpty) {
      final key = '${attempts.first.title}|null';
      if (seen.add(key)) {
        final search = await _get(Uri.https('lrclib.net', '/api/search', {
          'track_name': attempts.first.title,
        }));
        if (search.statusCode == 200) {
          final hit = pickSearchResult(
            _decodeList(search.body).map((j) => LrclibResult.fromJson(j)).toList(),
            track.duration,
          );
          if (hit != null) return hit;
        } else if (search.statusCode != 404) {
          throw LrclibUnavailableException(
              'GET /api/search: ${search.statusCode}');
        }
      }
    }
    return null;
  }

  /// Keeps hits within [durationToleranceSeconds] of the track length (all
  /// hits when the length is unknown), then prefers one with synced lyrics.
  /// Returns null when no hit is close enough.
  static LrclibResult? pickSearchResult(
    List<LrclibResult> results,
    Duration trackDuration, {
    String? artist,
  }) {
    final known = trackDuration > Duration.zero;
    final seconds = trackDuration.inMilliseconds / 1000;
    final wanted = artist == null ? null : _fold(artist);
    final close = known
        ? results
            .where((r) =>
                r.duration != null &&
                (r.duration! - seconds).abs() <= durationToleranceSeconds)
            .toList()
        // No length to compare: accept only hits by the same artist, so a
        // cover or an unrelated song with the same title is not shown.
        : wanted == null
            ? results
            : results.where((r) {
                final a = r.artistName == null ? '' : _fold(r.artistName!);
                return a.isNotEmpty && (a.contains(wanted) || wanted.contains(a));
              }).toList();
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
    title = _dropArtistPrefix(title, artist);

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

  /// "(feat. X)", "[ft. X]" or a trailing " feat. X" in a title.
  static final RegExp _featGroup = RegExp(
    r'\s*[\(\[]\s*(feat\.?|ft\.?|featuring|with)\s[^\)\]]*[\)\]]',
    caseSensitive: false,
  );
  static final RegExp _featTail = RegExp(
    r'\s+(feat\.?|ft\.?|featuring)\s.*$',
    caseSensitive: false,
  );

  /// Splits several artists written in one tag: "A, B", "A/ B", "A & B",
  /// "A feat. B", "A; B", Arabic comma.
  static final RegExp _artistSplit = RegExp(
    r'\s*(?:,|،|;|/|\\|\s&\s|\sx\s|\s(?:feat\.?|ft\.?|featuring|with)\s)\s*',
    caseSensitive: false,
  );

  static final RegExp _separator = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$');

  /// The title without any "feat." part.
  static String stripFeat(String title) => title
      .replaceAll(_featGroup, '')
      .replaceFirst(_featTail, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// The first of several artists ("Ho3ein, Epicure" gives "Ho3ein").
  static String primaryArtist(String artist) {
    final parts = artist
        .split(_artistSplit)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    return parts.isEmpty ? artist.trim() : parts.first;
  }

  /// Removes a leading "artist - " that a file name left in the title.
  static String _dropArtistPrefix(String title, String? artist) {
    if (artist == null) return title;
    final m = _separator.firstMatch(title);
    if (m == null) return title;
    final head = _fold(m.group(1)!);
    final a = _fold(artist);
    final first = _fold(primaryArtist(artist));
    if (head == a || head == first || a.contains(head) || head.contains(first)) {
      return m.group(2)!.trim();
    }
    return title;
  }

  /// The spellings to try, best first, without duplicates: the tags as they
  /// are, then the first artist alone, then each without "feat.", then the
  /// artist and title read from "Artist - Title" in the title or file name.
  static List<LrclibQuery> attemptsFor(Track track) {
    final base = LrclibQuery.fromTrack(track);
    final out = <LrclibQuery>[];
    final seen = <String>{};
    void add(String title, String? artist, {bool keepAlbum = false}) {
      if (title.isEmpty) return;
      final key = '${_fold(title)}|${artist == null ? '' : _fold(artist)}';
      if (!seen.add(key)) return;
      out.add(LrclibQuery(
        title: title,
        artist: artist,
        album: keepAlbum ? base.album : null,
        durationSeconds: base.durationSeconds,
      ));
    }

    final artists = <String?>[
      base.artist,
      if (base.artist != null) primaryArtist(base.artist!),
    ];
    final titles = <String>[base.title, stripFeat(base.title)];
    var first = true;
    for (final t in titles) {
      for (final a in artists) {
        add(t, a, keepAlbum: first);
        first = false;
      }
    }
    // File name "Eminem - 25 To Life.mp3" behind a different uploader tag.
    for (final raw in [track.title, _stem(track.fileName)]) {
      final parsed = splitArtistTitle(cleanText(raw));
      if (parsed == null) continue;
      add(parsed.$2, parsed.$1);
      add(stripFeat(parsed.$2), primaryArtist(parsed.$1));
    }
    return out;
  }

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

/// Lower-cased letters and digits only, for loose comparison.
String _fold(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
