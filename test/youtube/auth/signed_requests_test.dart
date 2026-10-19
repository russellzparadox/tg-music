import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';

import '../../support/yt_fakes.dart';
import '../fixture_loader.dart';

/// Records the requests a client sends and answers with [answer].
class _Recorder {
  _Recorder(this.answer);

  final http.Response Function(http.Request request) answer;
  final sent = <http.Request>[];

  http.Client get client => MockClient((request) async {
    sent.add(request);
    return answer(request);
  });
}

http.Response _ok(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

YtMusicApi _api(_Recorder recorder, YtSession? session) => YtMusicApi(
  client: InnertubeClient(
    httpClient: recorder.client,
    minInterval: Duration.zero,
    retryDelay: Duration.zero,
    sleep: (_) async {},
    auth: session,
  ),
);

void main() {
  setUp(Diagnostics.clear);

  test('a signed-in request carries the cookie, the hash and the fixed headers',
      () async {
    final session = await signedInTestSession(cookie: 'SAPISID=abc123; B=2');
    final rec = _Recorder((_) => _ok({'responseContext': {}}));
    final api = _api(rec, session);

    await api.browseHome();

    final headers = rec.sent.single.headers;
    expect(headers['Cookie'], 'SAPISID=abc123; B=2');
    expect(headers['Authorization'], startsWith('SAPISIDHASH '));
    expect(
      RegExp(r'^SAPISIDHASH \d+_[0-9a-f]{40}$').hasMatch(headers['Authorization']!),
      isTrue,
    );
    expect(headers['X-Goog-AuthUser'], '0');
    expect(headers['X-Origin'], 'https://music.youtube.com');
  });

  test('a signed-out request has none of the sign-in headers', () async {
    final rec = _Recorder((_) => _ok({'responseContext': {}}));
    await _api(rec, signedOutTestSession()).browseHome();

    final headers = rec.sent.single.headers;
    expect(headers.containsKey('Cookie'), isFalse);
    expect(headers.containsKey('Authorization'), isFalse);
    expect(headers.containsKey('X-Goog-AuthUser'), isFalse);
    expect(headers.containsKey('X-Origin'), isFalse);
  });

  test('a client without any session object sends no sign-in headers',
      () async {
    final rec = _Recorder((_) => _ok({'responseContext': {}}));
    await _api(rec, null).browseHome();
    expect(rec.sent.single.headers.containsKey('Cookie'), isFalse);
  });

  test('a 401 on a signed request marks the session expired', () async {
    final session = await signedInTestSession();
    final rec = _Recorder((_) => http.Response('{}', 401));
    final api = _api(rec, session);

    await expectLater(
      api.browseHome(),
      throwsA(
        isA<YtException>()
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.message, 'message', YtMessages.signInExpired),
      ),
    );
    expect(session.status, YtAuthStatus.expired);
    expect(session.credentials, isNull);
    expect(Diagnostics.text, isNot(contains('SAPISID')));
  });

  test('a 403 on a signed request also marks the session expired', () async {
    final session = await signedInTestSession();
    final api = _api(_Recorder((_) => http.Response('{}', 403)), session);
    await expectLater(api.browseHome(), throwsA(isA<YtException>()));
    expect(session.status, YtAuthStatus.expired);
  });

  test('a 403 on an anonymous request does not touch any session', () async {
    final session = signedOutTestSession();
    final api = _api(_Recorder((_) => http.Response('{}', 403)), session);
    await expectLater(api.browseHome(), throwsA(isA<YtException>()));
    expect(session.status, YtAuthStatus.signedOut);
  });

  test('an expired session sends anonymous requests until signed in again',
      () async {
    final session = await signedInTestSession();
    session.onRejected(401);
    final rec = _Recorder((_) => _ok({'responseContext': {}}));
    await _api(rec, session).browseHome();
    expect(rec.sent.single.headers.containsKey('Cookie'), isFalse);
  });

  test('signed-in calls the library needs refuse to run when signed out',
      () async {
    final rec = _Recorder((_) => _ok({}));
    final api = _api(rec, signedOutTestSession());
    await expectLater(
      api.likedSongs(),
      throwsA(
        isA<YtException>().having(
          (e) => e.message,
          'message',
          YtMessages.signInNeeded,
        ),
      ),
    );
    expect(rec.sent, isEmpty, reason: 'nothing is sent without a sign-in');
  });

  test('a signed-in browse of the home feed still parses the fixture',
      () async {
    final session = await signedInTestSession();
    final rec = _Recorder((_) => _ok(loadYtFixture('browse_home.json') as Object));
    final feed = await _api(rec, session).browseHome();
    expect(feed.shelves, isNotEmpty);
    expect(feed.shelves.first, isA<YtShelf>());
  });
}
