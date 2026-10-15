import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/lyrics/lrclib_client.dart';

import 'lyrics_fixtures.dart';

/// Scripted HTTP: records every URI and answers with [handler].
class _Scripted {
  _Scripted(this.handler);

  final Future<LrclibHttpResponse> Function(Uri uri, int call) handler;
  final List<Uri> calls = [];

  Future<LrclibHttpResponse> call(Uri uri) {
    calls.add(uri);
    return handler(uri, calls.length);
  }
}

LrclibClient _client(_Scripted http) => LrclibClient(
      fetcher: http.call,
      retryDelay: Duration.zero,
    );

void main() {
  group('LrclibClient exact match', () {
    test('200 on /api/get returns the synced lyrics', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(
            200,
            '{"syncedLyrics":"[00:01.00]hi\\n[00:02.00]there",'
            '"plainLyrics":"hi\\nthere","instrumental":false,"duration":185}',
          ));
      final result = await _client(http).fetch(lyricsTrack());

      expect(result, isNotNull);
      expect(result!.syncedLrc, '[00:01.00]hi\n[00:02.00]there');
      expect(result.plainLyrics, 'hi\nthere');
      expect(result.instrumental, isFalse);
      expect(http.calls, hasLength(1));
    });

    test('sends artist, title, album and whole-second duration', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(404, ''));
      await _client(http).fetch(lyricsTrack(
        title: 'Song (Official Video)',
        duration: const Duration(minutes: 3, seconds: 5, milliseconds: 600),
      ));

      final get = http.calls.first;
      expect(get.host, 'lrclib.net');
      expect(get.path, '/api/get');
      expect(get.queryParameters, {
        'artist_name': 'Artist',
        'track_name': 'Song',
        'album_name': 'Album',
        'duration': '186',
      });
    });

    test('omits album and duration when unknown or zero', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(
            200,
            '{"syncedLyrics":null,"plainLyrics":"x","instrumental":false}',
          ));
      await _client(http).fetch(lyricsTrack(
        album: 'Unknown album',
        duration: Duration.zero,
      ));

      expect(http.calls.first.queryParameters.containsKey('album_name'),
          isFalse);
      expect(http.calls.first.queryParameters.containsKey('duration'), isFalse);
    });

    test('404 falls through to search', () async {
      final http = _Scripted((uri, _) async {
        if (uri.path == '/api/get') return LrclibHttpResponse(404, '');
        return LrclibHttpResponse(200, '[]');
      });
      final result = await _client(http).fetch(lyricsTrack());

      expect(result, isNull);
      // get, search with the artist, then the title-only last resort.
      expect(http.calls.map((u) => u.path),
          ['/api/get', '/api/search', '/api/search']);
    });
  });

  group('LrclibClient search fallback', () {
    test('prefers a close hit with synced lyrics over a closer plain one',
        () async {
      final http = _Scripted((uri, _) async {
        if (uri.path == '/api/get') return LrclibHttpResponse(404, '');
        return LrclibHttpResponse(200, '''
[
  {"syncedLyrics":null,"plainLyrics":"far","duration":200},
  {"syncedLyrics":null,"plainLyrics":"plain only","duration":185},
  {"syncedLyrics":"[00:01.00]synced","plainLyrics":"synced","duration":184}
]''');
      });
      final result = await _client(http).fetch(lyricsTrack(
        duration: const Duration(seconds: 185),
      ));

      expect(result!.syncedLrc, '[00:01.00]synced');
    });

    test('takes no result when every hit is outside the 3 s tolerance',
        () async {
      final http = _Scripted((uri, _) async {
        if (uri.path == '/api/get') return LrclibHttpResponse(404, '');
        return LrclibHttpResponse(
          200,
          '[{"syncedLyrics":"[00:01.00]x","plainLyrics":"x","duration":200}]',
        );
      });
      final result = await _client(http).fetch(lyricsTrack(
        duration: const Duration(seconds: 185),
      ));

      expect(result, isNull);
    });

    test('unknown artist skips /api/get and omits artist_name', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(200, '[]'));
      await _client(http).fetch(lyricsTrack(artist: 'Unknown artist'));

      expect(http.calls, hasLength(1));
      expect(http.calls.single.path, '/api/search');
      expect(http.calls.single.queryParameters, {'track_name': 'Song'});
    });

    test('unknown artist takes "Artist - Title" from the title', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(404, ''));
      await _client(http).fetch(lyricsTrack(
        title: 'Daft Punk - One More Time (Official Video)',
        artist: 'Unknown artist',
      ));

      expect(
        http.calls.any((u) =>
            u.path == '/api/search' &&
            u.queryParameters['track_name'] == 'One More Time' &&
            u.queryParameters['artist_name'] == 'Daft Punk'),
        isTrue,
      );
    });

    test('unknown artist takes "Artist - Title" from the file name', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(404, ''));
      await _client(http).fetch(lyricsTrack(
        title: 'Untitled',
        artist: 'Unknown artist',
        fileName: 'Radiohead - Creep.mp3',
      ));

      expect(
        http.calls.any((u) =>
            u.path == '/api/search' &&
            u.queryParameters['track_name'] == 'Creep' &&
            u.queryParameters['artist_name'] == 'Radiohead'),
        isTrue,
      );
    });

    test('multiple artists fall back to the first one', () async {
      final http = _Scripted((uri, _) async {
        if (uri.path == '/api/get' &&
            uri.queryParameters['artist_name'] == 'Ho3ein') {
          return LrclibHttpResponse(200,
              '{"syncedLyrics":"[00:01.00]hi","plainLyrics":"hi","instrumental":false}');
        }
        return LrclibHttpResponse(404, '');
      });
      final result = await _client(http).fetch(lyricsTrack(
        title: 'Song',
        artist: 'Ho3ein, Epicure',
      ));

      expect(result!.syncedLrc, '[00:01.00]hi');
      expect(http.calls.first.queryParameters['artist_name'],
          'Ho3ein, Epicure');
    });

    test('a feat. part is dropped on the retry', () async {
      final http = _Scripted((uri, _) async {
        if (uri.path == '/api/get' &&
            uri.queryParameters['track_name'] == 'Song') {
          return LrclibHttpResponse(200,
              '{"syncedLyrics":null,"plainLyrics":"ok","instrumental":false}');
        }
        return LrclibHttpResponse(404, '');
      });
      final result = await _client(http).fetch(lyricsTrack(
        title: 'Song (feat. Someone)',
        artist: 'Naaji/ Tachi',
      ));

      expect(result!.plainLyrics, 'ok');
    });

    test('title still carrying the artist prefix is cleaned', () {
      final q = LrclibQuery.fromTrack(lyricsTrack(
        title: 'Eminem - 25 To Life.mp3',
        artist: 'Eminem',
      ));
      expect(q.title, '25 To Life');
      expect(q.artist, 'Eminem');
    });

    test('without a length only a hit by the same artist is taken', () {
      final hit = LrclibClient.pickSearchResult(
        [
          const LrclibResult(plainLyrics: 'cover', artistName: 'Other'),
          const LrclibResult(plainLyrics: 'right', artistName: 'Eminem'),
        ],
        Duration.zero,
        artist: 'Eminem',
      );
      expect(hit!.plainLyrics, 'right');
    });
  });

  group('LrclibClient failures', () {
    test('a socket error is retried once, then reported as unavailable',
        () async {
      final http = _Scripted((uri, _) async {
        throw SocketException('offline');
      });

      await expectLater(
        _client(http).fetch(lyricsTrack()),
        throwsA(isA<LrclibUnavailableException>()),
      );
      expect(http.calls, hasLength(2));
    });

    test('a 5xx once then 200 succeeds after one retry', () async {
      final http = _Scripted((uri, call) async {
        if (call == 1) return LrclibHttpResponse(503, '');
        return LrclibHttpResponse(
          200,
          '{"syncedLyrics":"[00:01.00]ok","plainLyrics":null,"instrumental":false}',
        );
      });
      final result = await _client(http).fetch(lyricsTrack());

      expect(result!.syncedLrc, '[00:01.00]ok');
      expect(http.calls, hasLength(2));
    });

    test('a 5xx twice is unavailable, not a miss', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(500, ''));

      await expectLater(
        _client(http).fetch(lyricsTrack()),
        throwsA(isA<LrclibUnavailableException>()),
      );
    });

    test('an unexpected status is unavailable, not a miss', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(400, ''));

      await expectLater(
        _client(http).fetch(lyricsTrack()),
        throwsA(isA<LrclibUnavailableException>()),
      );
    });

    test('an unreadable 200 body is unavailable', () async {
      final http = _Scripted((uri, _) async => LrclibHttpResponse(200, '<html>'));

      await expectLater(
        _client(http).fetch(lyricsTrack()),
        throwsA(isA<LrclibUnavailableException>()),
      );
    });

    test('other errors from the transport are unavailable', () async {
      final http = _Scripted((uri, _) async {
        throw StateError('tls');
      });

      await expectLater(
        _client(http).fetch(lyricsTrack()),
        throwsA(isA<LrclibUnavailableException>()),
      );
      expect(http.calls, hasLength(1));
    });
  });

  group('LrclibClient.pickSearchResult', () {
    test('with an unknown track length, takes the first synced hit', () {
      final picked = LrclibClient.pickSearchResult(
        const [
          LrclibResult(plainLyrics: 'plain'),
          LrclibResult(syncedLrc: '[00:01.00]synced'),
        ],
        Duration.zero,
      );
      expect(picked!.syncedLrc, '[00:01.00]synced');
    });

    test('with an unknown track length and no synced hit, takes the first',
        () {
      final picked = LrclibClient.pickSearchResult(
        const [LrclibResult(plainLyrics: 'a'), LrclibResult(plainLyrics: 'b')],
        Duration.zero,
      );
      expect(picked!.plainLyrics, 'a');
    });

    test('a hit without a duration is not close enough when length is known',
        () {
      final picked = LrclibClient.pickSearchResult(
        const [LrclibResult(syncedLrc: '[00:01.00]x')],
        const Duration(minutes: 3),
      );
      expect(picked, isNull);
    });
  });

  group('LrclibQuery cleaning', () {
    test('strips upload noise and file suffixes', () {
      expect(LrclibQuery.cleanText('Song (Official Video)'), 'Song');
      expect(LrclibQuery.cleanText('Song [HD]'), 'Song');
      expect(LrclibQuery.cleanText('Song (Lyrics)'), 'Song');
      expect(LrclibQuery.cleanText('Song.flac'), 'Song');
      expect(LrclibQuery.cleanText('  Song   Name  '), 'Song Name');
    });

    test('keeps brackets that are part of the title', () {
      expect(
        LrclibQuery.cleanText('Track (feat. Someone)'),
        'Track (feat. Someone)',
      );
      expect(LrclibQuery.cleanText('Song (Live)'), 'Song (Live)');
    });

    test('splitArtistTitle needs a spaced separator', () {
      expect(LrclibQuery.splitArtistTitle('A - B'), ('A', 'B'));
      expect(LrclibQuery.splitArtistTitle('Well-known'), isNull);
      expect(LrclibQuery.splitArtistTitle('Plain'), isNull);
    });

    test('a known artist and album are used as they are', () {
      final q = LrclibQuery.fromTrack(lyricsTrack(
        title: 'Song',
        artist: 'Known',
        album: 'Record',
        duration: const Duration(seconds: 90),
      ));
      expect(q.title, 'Song');
      expect(q.artist, 'Known');
      expect(q.album, 'Record');
      expect(q.durationSeconds, 90);
    });
  });
}
