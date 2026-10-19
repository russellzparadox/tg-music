import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';

import '../fixture_loader.dart';

/// One recorded request: the endpoint path, the client id header and body.
class _Sent {
  _Sent(this.request);

  final http.Request request;

  String get endpoint => request.url.pathSegments.last;
  String get clientId => request.headers['X-YouTube-Client-Name'] ?? '';
  Map<String, dynamic> get body =>
      jsonDecode(request.body) as Map<String, dynamic>;
}

/// A MockClient that records every request and answers from [handler].
class _Recorder {
  _Recorder(this.handler);

  final Future<http.Response> Function(_Sent sent) handler;
  final sent = <_Sent>[];

  http.Client get client => MockClient((request) async {
    final entry = _Sent(request);
    sent.add(entry);
    return handler(entry);
  });
}

YtMusicApi _api(_Recorder recorder) => YtMusicApi(
  client: InnertubeClient(
    httpClient: recorder.client,
    minInterval: Duration.zero,
    retryDelay: Duration.zero,
    sleep: (_) async {},
  ),
);

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

/// A player answer with only ciphered audio.
Map<String, dynamic> _cipherOnly() => {
  'playabilityStatus': {'status': 'OK'},
  'streamingData': {
    'adaptiveFormats': [
      {
        'itag': 251,
        'mimeType': 'audio/webm; codecs="opus"',
        'signatureCipher': 's=abc&url=https%3A%2F%2Fx',
      },
    ],
  },
};

/// A player answer with a direct itag 140 URL.
Map<String, dynamic> _direct140() => {
  'playabilityStatus': {'status': 'OK'},
  'streamingData': {
    'adaptiveFormats': [
      {
        'itag': 140,
        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
        'bitrate': 129000,
        'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&expire=1792000000',
      },
    ],
  },
};

void main() {
  group('search', () {
    test('filter songs sends the ytmusicapi songs params', () async {
      final recorder = _Recorder((_) async => _json({}));
      final api = _api(recorder);

      await api.search('midnight drive', filter: YtSearchFilter.songs);

      final body = recorder.sent.single.body;
      expect(recorder.sent.single.endpoint, 'search');
      expect(body['query'], 'midnight drive');
      expect(body['params'], 'EgWKAQIIAWoMEA4QChADEAQQCRAF');
    });

    test('unfiltered search sends no params', () async {
      final recorder = _Recorder((_) async => _json({}));
      await _api(recorder).search('  abc  ');

      final body = recorder.sent.single.body;
      expect(body['query'], 'abc');
      expect(body.containsKey('params'), isFalse);
    });

    test('request body matches the golden body', () async {
      final recorder = _Recorder((_) async => _json({}));
      final api = YtMusicApi(
        client: InnertubeClient(
          httpClient: recorder.client,
          minInterval: Duration.zero,
          locale: YtLocale.fallback,
          sleep: (_) async {},
        ),
      );
      await api.search('midnight drive', filter: YtSearchFilter.songs);
      expect(
        recorder.sent.single.body,
        loadYtFixture('golden/body_search_songs.json'),
      );
    });

    test('parses the answer', () async {
      final recorder = _Recorder(
        (_) async => _json(loadYtFixture('search_songs.json')!),
      );
      final result = await _api(recorder).search('x');
      expect(result.songs, hasLength(3));
    });

    test('an empty query makes no request', () async {
      final recorder = _Recorder((_) async => _json({}));
      final result = await _api(recorder).search('   ');
      expect(result.isEmpty, isTrue);
      expect(recorder.sent, isEmpty);
    });
  });

  group('next', () {
    test('defaults to the radio playlist RDAMVM + videoId', () async {
      final recorder = _Recorder(
        (_) async => _json(loadYtFixture('next_radio.json')!),
      );
      final radio = await _api(recorder).next('Kx9bT2mQe7A');

      final body = recorder.sent.single.body;
      expect(recorder.sent.single.endpoint, 'next');
      expect(body['videoId'], 'Kx9bT2mQe7A');
      expect(body['playlistId'], 'RDAMVMKx9bT2mQe7A');
      expect(body['isAudioOnly'], isTrue);
      expect(radio.songs, hasLength(3));
      expect(radio.continuation, isNotNull);
    });

    test('nextContinuation sends only the token', () async {
      final recorder = _Recorder(
        (_) async => _json(loadYtFixture('next_continuation.json')!),
      );
      final radio = await _api(recorder).nextContinuation('TOKEN');

      expect(recorder.sent.single.body.containsKey('videoId'), isFalse);
      expect(recorder.sent.single.body['continuation'], 'TOKEN');
      expect(radio.songs, hasLength(2));
    });

    test('a bad video id throws before any request', () async {
      final recorder = _Recorder((_) async => _json({}));
      expect(() => _api(recorder).next('short'), throwsArgumentError);
      expect(recorder.sent, isEmpty);
    });
  });

  group('browse', () {
    test('home uses FEmusic_home', () async {
      final recorder = _Recorder(
        (_) async => _json(loadYtFixture('browse_home.json')!),
      );
      final feed = await _api(recorder).browseHome();
      expect(recorder.sent.single.body['browseId'], 'FEmusic_home');
      expect(feed.shelves, isNotEmpty);
    });

    test('playlist adds the VL prefix once, with or without it', () async {
      final recorder = _Recorder(
        (_) async => _json(loadYtFixture('browse_playlist.json')!),
      );
      final api = _api(recorder);

      final a = await api.browsePlaylist('PLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');
      final b = await api.browsePlaylist('VLPLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');

      expect(
        recorder.sent[0].body['browseId'],
        'VLPLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu',
      );
      expect(
        recorder.sent[1].body['browseId'],
        'VLPLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu',
      );
      expect(a.playlist.playlistId, b.playlist.playlistId);
    });

    test('album and artist send the given browse id', () async {
      final recorder = _Recorder((_) async => _json({}));
      final api = _api(recorder);
      await api.browseAlbum('MPREb_NlQx7vTa2Rw');
      await api.browseArtist('UCa1bK3oPq9xYt7wLz2NfM0A');
      expect(recorder.sent[0].body['browseId'], 'MPREb_NlQx7vTa2Rw');
      expect(recorder.sent[1].body['browseId'], 'UCa1bK3oPq9xYt7wLz2NfM0A');
    });

    test('playlist continuation sends the token', () async {
      final recorder = _Recorder(
        (_) async => _json(loadYtFixture('browse_playlist_continuation.json')!),
      );
      final page = await _api(recorder).browsePlaylistContinuation('TOK');
      expect(recorder.sent.single.body['continuation'], 'TOK');
      expect(page.songs, hasLength(2));
    });
  });

  group('player', () {
    test(
      'ANDROID_VR is tried first; a direct URL there is returned alone',
      () async {
        final recorder = _Recorder((_) async => _json(_direct140()));
        final result = await _api(recorder).player('Kx9bT2mQe7A');

        expect(recorder.sent, hasLength(1));
        expect(recorder.sent.single.clientId, '28');
        expect(result, isA<YtStreamInfo>());
        expect((result as YtStreamInfo).clientName, 'ANDROID_VR');
      },
    );

    test(
      'ciphered on ANDROID_VR then direct on IOS: IOS wins, in order',
      () async {
        final recorder = _Recorder((sent) async {
          return _json(sent.clientId == '28' ? _cipherOnly() : _direct140());
        });
        final result = await _api(recorder).player('Kx9bT2mQe7A');

        expect(recorder.sent.map((s) => s.clientId), ['28', '5']);
        expect(
          recorder.sent.map((s) => s.body['context']['client']['clientName']),
          ['ANDROID_VR', 'IOS'],
        );
        expect((result as YtStreamInfo).clientName, 'IOS');
      },
    );

    test(
      'ciphered on both clients gives YtNeedsDecipher from ANDROID_VR',
      () async {
        final recorder = _Recorder((_) async => _json(_cipherOnly()));
        final result = await _api(recorder).player('Kx9bT2mQe7A');

        expect(recorder.sent, hasLength(2));
        expect(result, isA<YtNeedsDecipher>());
        expect((result as YtNeedsDecipher).clientName, 'ANDROID_VR');
      },
    );

    test('ciphered on one client beats unavailable on the other', () async {
      final recorder = _Recorder((sent) async {
        return _json(
          sent.clientId == '28'
              ? _cipherOnly()
              : {
                  'playabilityStatus': {
                    'status': 'UNPLAYABLE',
                    'reason': 'Nope',
                  },
                },
        );
      });
      final result = await _api(recorder).player('Kx9bT2mQe7A');
      expect(result, isA<YtNeedsDecipher>());
    });

    test('a network failure on ANDROID_VR still tries IOS', () async {
      final recorder = _Recorder((sent) async {
        if (sent.clientId == '28') throw http.ClientException('reset');
        return _json(_direct140());
      });
      final result = await _api(recorder).player('Kx9bT2mQe7A');
      expect((result as YtStreamInfo).clientName, 'IOS');
    });

    test(
      'both clients failing on the network throws a friendly error',
      () async {
        final recorder = _Recorder(
          (_) async => throw http.ClientException('down'),
        );
        await expectLater(
          _api(recorder).player('Kx9bT2mQe7A'),
          throwsA(
            isA<YtException>().having(
              (e) => e.message,
              'message',
              YtMessages.offline,
            ),
          ),
        );
        expect(recorder.sent, hasLength(2));
      },
    );

    test(
      'unplayable on both clients gives YtUnavailable, not a throw',
      () async {
        final recorder = _Recorder(
          (_) async => _json(loadYtFixture('player_unplayable.json')!),
        );
        final result = await _api(recorder).player('Kx9bT2mQe7A');
        expect(result, isA<YtUnavailable>());
        expect((result as YtUnavailable).retryable, isFalse);
      },
    );

    test('request body matches the golden body for ANDROID_VR', () async {
      final recorder = _Recorder((_) async => _json(_direct140()));
      final api = YtMusicApi(
        client: InnertubeClient(
          httpClient: recorder.client,
          minInterval: Duration.zero,
          locale: YtLocale.fallback,
          sleep: (_) async {},
        ),
      );
      await api.player('Kx9bT2mQe7A');
      expect(
        recorder.sent.single.body,
        loadYtFixture('golden/body_player_android_vr.json'),
      );
    });

    test('invalid video ids are rejected before any request', () async {
      final recorder = _Recorder((_) async => _json({}));
      expect(
        () => _api(recorder).player('https://youtu.be/x'),
        throwsArgumentError,
      );
      expect(recorder.sent, isEmpty);
    });
  });

  test('YtSearchFilter.all has no params', () {
    expect(YtSearchFilter.all.params, isNull);
    expect(YtSearchFilter.albums.params, isNotNull);
    expect(YtSearchFilter.playlists.params, isNotNull);
  });
}
