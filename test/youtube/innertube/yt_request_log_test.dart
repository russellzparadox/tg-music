import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/innertube/parsers/browse_parser.dart';

YtMusicApi _api(http.Client http) => YtMusicApi(
  client: InnertubeClient(
    httpClient: http,
    retryDelay: Duration.zero,
    minInterval: Duration.zero,
    sleep: (_) async {},
  ),
);

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=UTF-8'},
);

void main() {
  setUp(Diagnostics.clear);

  test('a request is logged at start and at the answer, without the key', () async {
    late Uri seen;
    final api = _api(
      MockClient((request) async {
        seen = request.url;
        return _json({'contents': {}});
      }),
    );
    final feed = await api.browseHome();

    expect(feed.shelves, isEmpty);
    expect(seen.toString(), startsWith('https://music.youtube.com/youtubei/v1/browse?'));
    expect(seen.queryParameters['prettyPrint'], 'false');
    expect(seen.queryParameters['key'], webRemixKey);

    final lines = Diagnostics.lines.join('\n');
    expect(lines, contains('request browse (WEB_REMIX) attempt 1'));
    expect(RegExp(r'browse \(WEB_REMIX\): HTTP 200 in \d+ ms, \d+ bytes').hasMatch(lines),
        isTrue);
    expect(lines, isNot(contains(webRemixKey)));
    expect(lines, isNot(contains('https://')));
  });

  test('a zero-shelf answer logs the top-level keys (names only)', () async {
    final api = _api(
      MockClient((_) async => _json({
        'responseContext': {'visitorData': 'SECRET-VISITOR'},
        'contents': {'somethingElseRenderer': {}},
      })),
    );
    await api.browseHome();

    final lines = Diagnostics.lines.join('\n');
    expect(lines, contains('parse home: nothing found'));
    expect(lines, contains('top-level keys: [responseContext, contents]'));
    expect(lines, contains('contents keys: [somethingElseRenderer]'));
    expect(lines, isNot(contains('SECRET-VISITOR')));
  });

  test('a parsed home logs the shelf and item counts', () {
    final feed = parseHome({
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {'contents': <Object>[]},
                },
              },
            },
          ],
        },
      },
    });
    expect(feed.shelves, isEmpty);
    expect(
      Diagnostics.lines.any((l) => l.contains('parse home: 0 shelf(s), 0 item(s)')),
      isTrue,
    );
  });

  test('a network error is logged by type only, never with its URL', () async {
    final api = _api(
      MockClient(
        (_) async => throw http.ClientException(
          'Connection failed: https://music.youtube.com/youtubei/v1/browse?key=$webRemixKey',
        ),
      ),
    );
    await expectLater(
      api.browseHome(),
      throwsA(isA<YtException>().having((e) => e.network, 'network', isTrue)),
    );

    final lines = Diagnostics.lines.join('\n');
    expect(lines, contains('network error ClientException'));
    expect(lines, isNot(contains(webRemixKey)));
    expect(lines, isNot(contains('https://')));
  });

  test('an HTTP error is logged with its status', () async {
    final api = _api(MockClient((_) async => http.Response('nope', 404)));
    await expectLater(api.browseHome(), throwsA(isA<YtException>()));
    expect(
      Diagnostics.lines.any((l) => l.contains('HTTP 404')),
      isTrue,
    );
  });
}
