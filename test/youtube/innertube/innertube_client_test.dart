import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';

import '../fixture_loader.dart';

/// Client with no real waiting: retry delays and pacing are no-ops.
InnertubeClient _client(
  http.Client http, {
  YtLocale locale = const YtLocale(hl: 'fa', gl: 'IR'),
  Duration timeout = const Duration(seconds: 5),
}) => InnertubeClient(
  httpClient: http,
  locale: locale,
  timeout: timeout,
  retryDelay: Duration.zero,
  minInterval: Duration.zero,
  sleep: (_) async {},
);

http.Response _json(Map<String, Object?> body, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=UTF-8'},
    );

void main() {
  group('request context (golden)', () {
    test('WEB_REMIX with a Persian device locale', () {
      final body = buildInnertubeBody(
        client: YtClients.webRemix,
        locale: const YtLocale(hl: 'fa', gl: 'IR'),
        body: const {},
      );
      expect(body, loadYtFixture('golden/context_web_remix_fa_ir.json'));
    });

    test('ANDROID_VR', () {
      final body = buildInnertubeBody(
        client: YtClients.androidVr,
        locale: YtLocale.fallback,
        body: const {},
      );
      expect(body, loadYtFixture('golden/context_android_vr_en_us.json'));
    });

    test('IOS', () {
      final body = buildInnertubeBody(
        client: YtClients.ios,
        locale: YtLocale.fallback,
        body: const {},
      );
      expect(body, loadYtFixture('golden/context_ios_en_us.json'));
    });

    test('the endpoint body is appended after the context', () {
      final body = buildInnertubeBody(
        client: YtClients.androidVr,
        locale: YtLocale.fallback,
        body: const {'videoId': 'Kx9bT2mQe7A', 'contentCheckOk': true},
      );
      expect(body.keys.first, 'context');
      expect(body['videoId'], 'Kx9bT2mQe7A');
    });

    test('contexts are fresh maps, so a caller cannot change the config', () {
      final first = YtClients.webRemix.contextFor(YtLocale.fallback);
      (first['client'] as Map<String, dynamic>)['clientName'] = 'HACKED';
      expect(
        YtClients.webRemix.contextFor(
          YtLocale.fallback,
        )['client']['clientName'],
        'WEB_REMIX',
      );
    });
  });

  group('headers', () {
    test('ANDROID_VR headers carry the client id, version and origin', () {
      final headers = innertubeHeaders(YtClients.androidVr);
      expect(headers['X-Goog-Api-Format-Version'], '1');
      expect(headers['X-YouTube-Client-Name'], '28');
      expect(headers['X-YouTube-Client-Version'], '1.65.10');
      expect(headers['Origin'], 'https://music.youtube.com');
      expect(headers['Referer'], 'https://music.youtube.com/');
      expect(headers['Content-Type'], startsWith('application/json'));
      expect(
        headers['User-Agent'],
        startsWith('com.google.android.apps.youtube.vr'),
      );
    });

    test('WEB_REMIX uses id 67 and a browser user agent', () {
      final headers = innertubeHeaders(YtClients.webRemix);
      expect(headers['X-YouTube-Client-Name'], '67');
      expect(headers['User-Agent'], contains('Chrome/'));
    });
  });

  group('post', () {
    test('POSTs JSON to the endpoint with prettyPrint=false', () async {
      late http.Request sent;
      final client = _client(
        MockClient((request) async {
          sent = request;
          return _json({'ok': true});
        }),
      );

      final result = await client.post('search', {'query': 'abc'});

      expect(result, {'ok': true});
      expect(sent.method, 'POST');
      expect(
        sent.url.toString(),
        'https://music.youtube.com/youtubei/v1/search'
        '?key=$webRemixKey&prettyPrint=false',
      );
      expect(sent.headers['X-YouTube-Client-Name'], '67');
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(body['query'], 'abc');
      expect(body['context']['client']['hl'], 'fa');
      expect(body['context']['client']['gl'], 'IR');
    });

    test('one retry on 5xx, then success', () async {
      var calls = 0;
      final client = _client(
        MockClient((request) async {
          calls++;
          return calls == 1 ? http.Response('busy', 503) : _json({'n': calls});
        }),
      );

      expect(await client.post('browse', {}), {'n': 2});
      expect(calls, 2);
    });

    test('a second 5xx becomes a retryable friendly error', () async {
      var calls = 0;
      final client = _client(
        MockClient((request) async {
          calls++;
          return http.Response('down', 500);
        }),
      );

      await expectLater(
        client.post('browse', {}),
        throwsA(
          isA<YtException>()
              .having((e) => e.message, 'message', YtMessages.serverTrouble)
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.retryable, 'retryable', isTrue),
        ),
      );
      expect(calls, 2);
    });

    test('4xx is not retried and gives a friendly message', () async {
      var calls = 0;
      final client = _client(
        MockClient((request) async {
          calls++;
          return http.Response('gone', 404);
        }),
      );

      await expectLater(
        client.post('browse', {}),
        throwsA(
          isA<YtException>()
              .having((e) => e.message, 'message', YtMessages.notFound)
              .having((e) => e.retryable, 'retryable', isFalse),
        ),
      );
      expect(calls, 1);
    });

    test(
      '429 is retryable with a rate-limit message and no retry loop',
      () async {
        var calls = 0;
        final client = _client(
          MockClient((request) async {
            calls++;
            return http.Response('slow down', 429);
          }),
        );

        await expectLater(
          client.post('browse', {}),
          throwsA(
            isA<YtException>()
                .having((e) => e.message, 'message', YtMessages.rateLimited)
                .having((e) => e.retryable, 'retryable', isTrue),
          ),
        );
        expect(calls, 1);
      },
    );

    test('a thrown network error becomes an offline message', () async {
      final client = _client(
        MockClient((request) async {
          throw http.ClientException('no route to host');
        }),
      );

      await expectLater(
        client.post('next', {}),
        throwsA(
          isA<YtException>()
              .having((e) => e.message, 'message', YtMessages.offline)
              .having((e) => e.network, 'network', isTrue),
        ),
      );
    });

    test('a slow answer times out with a friendly message', () async {
      final client = _client(
        MockClient((request) async {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return _json({});
        }),
        timeout: const Duration(milliseconds: 10),
      );

      await expectLater(
        client.post('next', {}),
        throwsA(
          isA<YtException>()
              .having((e) => e.message, 'message', YtMessages.timeout)
              .having((e) => e.network, 'network', isTrue),
        ),
      );
    });

    test('a body that is not a JSON object is a friendly error', () async {
      final client = _client(
        MockClient((request) async => http.Response('[1, 2]', 200)),
      );
      await expectLater(
        client.post('next', {}),
        throwsA(
          isA<YtException>().having(
            (e) => e.message,
            'message',
            YtMessages.unreadable,
          ),
        ),
      );
    });
  });

  test('YtMessages.forStatus maps common codes', () {
    expect(YtMessages.forStatus(403), YtMessages.refused);
    expect(YtMessages.forStatus(404), YtMessages.notFound);
    expect(YtMessages.forStatus(429), YtMessages.rateLimited);
    expect(YtMessages.forStatus(502), YtMessages.serverTrouble);
    expect(YtMessages.forStatus(418), contains('418'));
  });
}
