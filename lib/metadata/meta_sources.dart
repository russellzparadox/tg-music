import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/diagnostics.dart';
import 'meta_candidate.dart';

// ---- parsers (pure) ----

Map<String, Object?> _object(String body) {
  final json = jsonDecode(body);
  if (json is! Map) throw const FormatException('expected a JSON object');
  return json.cast<String, Object?>();
}

String? _text(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

int? _yearOf(Object? date) {
  final s = _text(date);
  if (s == null || s.length < 4) return null;
  final y = int.tryParse(s.substring(0, 4));
  return y != null && y > 1000 && y < 3000 ? y : null;
}

Duration? _ms(Object? v) => v is num && v > 0 ? Duration(milliseconds: v.round()) : null;

/// iTunes Search API (`entity=song`). Artwork URLs are upgraded from 100x100
/// to 600x600.
List<MetaCandidate> parseItunes(String body) {
  final results = _object(body)['results'];
  if (results is! List) return const [];
  final out = <MetaCandidate>[];
  for (final r in results) {
    if (r is! Map) continue;
    final title = _text(r['trackName']);
    final artist = _text(r['artistName']);
    if (title == null || artist == null) continue;
    final art = _text(r['artworkUrl100']);
    out.add(MetaCandidate(
      title: title,
      artist: artist,
      sources: {MetaSource.itunes},
      album: _text(r['collectionName']),
      genre: _text(r['primaryGenreName']),
      year: _yearOf(r['releaseDate']),
      trackNumber: r['trackNumber'] is int && (r['trackNumber'] as int) > 0
          ? r['trackNumber'] as int
          : null,
      duration: _ms(r['trackTimeMillis']),
      artworkUrl: art?.replaceFirstMapped(
          RegExp(r'/\d+x\d+(bb)?\.(jpg|png)$'), (m) => '/600x600bb.${m[2]}'),
    ));
  }
  return out;
}

/// Deezer search. Lengths are in seconds; the search gives no year, genre or
/// track number.
List<MetaCandidate> parseDeezer(String body) {
  final json = _object(body);
  if (json['error'] != null) {
    throw FormatException('Deezer error: ${json['error']}');
  }
  final data = json['data'];
  if (data is! List) return const [];
  final out = <MetaCandidate>[];
  for (final r in data) {
    if (r is! Map) continue;
    final title = _text(r['title']);
    final artist = r['artist'] is Map ? _text((r['artist'] as Map)['name']) : null;
    if (title == null || artist == null) continue;
    final album = r['album'] is Map ? r['album'] as Map : const {};
    final seconds = r['duration'];
    out.add(MetaCandidate(
      title: title,
      artist: artist,
      sources: {MetaSource.deezer},
      album: _text(album['title']),
      duration: seconds is num && seconds > 0
          ? Duration(seconds: seconds.round())
          : null,
      artworkUrl: _text(album['cover_big']) ??
          _text(album['cover_xl']) ??
          _text(album['cover_medium']),
    ));
  }
  return out;
}

/// MusicBrainz recording search. Uses the earliest dated release of each
/// recording; the cover comes from the Cover Art Archive for that release.
List<MetaCandidate> parseMusicBrainz(String body) {
  final recordings = _object(body)['recordings'];
  if (recordings is! List) return const [];
  final out = <MetaCandidate>[];
  for (final r in recordings) {
    if (r is! Map) continue;
    final title = _text(r['title']);
    final credit = r['artist-credit'];
    if (title == null || credit is! List) continue;
    final artist = credit.whereType<Map>().map((c) {
      final name = _text(c['name']) ??
          (c['artist'] is Map ? _text((c['artist'] as Map)['name']) : null) ??
          '';
      return '$name${c['joinphrase'] is String ? c['joinphrase'] : ''}';
    }).join().trim();
    if (artist.isEmpty) continue;

    Map? release;
    final releases = r['releases'];
    if (releases is List) {
      for (final rel in releases.whereType<Map>()) {
        if (release == null) {
          release = rel;
          continue;
        }
        final a = _text(rel['date']), b = _text(release['date']);
        if (a != null && (b == null || a.compareTo(b) < 0)) release = rel;
      }
    }
    int? trackNumber;
    final media = release?['media'];
    if (media is List && media.isNotEmpty && media.first is Map) {
      final tracks = (media.first as Map)['track'];
      if (tracks is List && tracks.isNotEmpty && tracks.first is Map) {
        trackNumber = int.tryParse('${(tracks.first as Map)['number']}');
      }
    }
    final releaseId = _text(release?['id']);
    out.add(MetaCandidate(
      title: title,
      artist: artist,
      sources: {MetaSource.musicbrainz},
      album: _text(release?['title']),
      year: _yearOf(release?['date']),
      trackNumber: trackNumber,
      duration: _ms(r['length']),
      artworkUrl: releaseId == null
          ? null
          : 'https://coverartarchive.org/release/$releaseId/front-500',
    ));
  }
  return out;
}

// ---- client ----

class MetaHttpResponse {
  const MetaHttpResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

typedef MetaFetcher = Future<MetaHttpResponse> Function(Uri uri);
typedef MetaBytesFetcher = Future<List<int>?> Function(Uri uri);

/// Every requested source failed (offline, blocked, rate limited).
class MetaUnavailableException implements Exception {
  const MetaUnavailableException(this.causes);
  final List<Object> causes;

  @override
  String toString() => 'MetaUnavailableException: $causes';
}

/// Looks songs up on iTunes, Deezer and MusicBrainz. All three are free and
/// need no key. Plain dart:io HttpClient, which follows the system proxy like
/// the lyrics client.
class MetadataClient {
  MetadataClient({
    MetaFetcher? fetcher,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
    this.musicBrainzInterval = const Duration(milliseconds: 1100),
  })  : _fetch = fetcher ?? _httpGet,
        _delay = delay ?? Future<void>.delayed,
        _now = now ?? DateTime.now;

  static const userAgent =
      'TGMusic/0.4 (https://github.com/russellzparadox/tg-music)';
  static const requestTimeout = Duration(seconds: 12);

  final MetaFetcher _fetch;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;

  /// MusicBrainz asks for at most one request per second.
  final Duration musicBrainzInterval;

  Future<void> _mbChain = Future<void>.value();
  DateTime? _lastMb;

  /// Candidates from [sources], merged and ranked best first. A source that
  /// fails is skipped; throws [MetaUnavailableException] only when all fail.
  Future<List<MetaCandidate>> search(
    MetaQuery query, {
    Set<MetaSource> sources = const {
      MetaSource.itunes,
      MetaSource.deezer,
      MetaSource.musicbrainz,
    },
    int limit = 15,
  }) async {
    if (query.title.trim().isEmpty) return const [];
    final errors = <Object>[];
    final lists = await Future.wait([
      for (final s in sources)
        _one(s, query).catchError((Object e) {
          Diagnostics.log('meta', '${s.name} failed: $e');
          errors.add(e);
          return const <MetaCandidate>[];
        }),
    ]);
    if (errors.length == sources.length && sources.isNotEmpty) {
      throw MetaUnavailableException(errors);
    }
    final merged = MetaRanker.merge([for (final l in lists) ...l]);
    final ranked = MetaRanker.rank(query, merged);
    return ranked.length > limit ? ranked.sublist(0, limit) : ranked;
  }

  Future<List<MetaCandidate>> _one(MetaSource s, MetaQuery q) async {
    final text = q.searchText;
    switch (s) {
      case MetaSource.itunes:
        final r = await _get(Uri.https('itunes.apple.com', '/search',
            {'term': text, 'entity': 'song', 'limit': '10'}));
        return parseItunes(r.body);
      case MetaSource.deezer:
        final r = await _get(
            Uri.https('api.deezer.com', '/search', {'q': text, 'limit': '10'}));
        return parseDeezer(r.body);
      case MetaSource.musicbrainz:
        final lucene = StringBuffer('recording:"${_lucene(q.title)}"');
        if (q.artist != null) lucene.write(' AND artist:"${_lucene(q.artist!)}"');
        final r = await _throttledMb(() => _get(Uri.https(
            'musicbrainz.org', '/ws/2/recording', {
          'query': lucene.toString(),
          'fmt': 'json',
          'limit': '10',
        })));
        return parseMusicBrainz(r.body);
    }
  }

  static String _lucene(String s) =>
      s.replaceAll(RegExp(r'["\\]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  Future<T> _throttledMb<T>(Future<T> Function() run) async {
    final prev = _mbChain;
    final mine = Completer<void>();
    _mbChain = mine.future;
    try {
      await prev;
      final last = _lastMb;
      if (last != null) {
        final wait = musicBrainzInterval - _now().difference(last);
        if (wait > Duration.zero) await _delay(wait);
      }
      _lastMb = _now();
      return await run();
    } finally {
      mine.complete();
    }
  }

  Future<MetaHttpResponse> _get(Uri uri) async {
    final r = await _fetch(uri).timeout(requestTimeout);
    if (r.statusCode != 200) {
      throw HttpException('${uri.host}: HTTP ${r.statusCode}');
    }
    return r;
  }

  static Future<MetaHttpResponse> _httpGet(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = userAgent;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      return MetaHttpResponse(response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads a cover (up to 5 MB). Null when it is not a usable image.
  static Future<List<int>?> fetchImageBytes(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = userAgent;
    try {
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 5 * 1024 * 1024) return null;
      }
      return looksLikeImage(bytes) ? bytes : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// JPEG, PNG or WebP magic bytes.
  static bool looksLikeImage(List<int> b) {
    if (b.length < 100) return false;
    if (b[0] == 0xFF && b[1] == 0xD8) return true;
    if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return true;
    return b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46;
  }
}
