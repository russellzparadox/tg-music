import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/scrobble/lastfm_client.dart';
import 'package:tg_music/scrobble/lastfm_config.dart';
import 'package:tg_music/scrobble/scrobble_models.dart';

const _keys = LastfmKeys('key123', 'sec');

String _md5(String s) => md5.convert(utf8.encode(s)).toString();

void main() {
  group('api_sig', () {
    test('sorts by name, concatenates, appends secret, skips format/callback', () {
      final params = <String, String>{
        'method': 'auth.getMobileSession',
        'username': 'bob',
        'password': 'pw',
        'api_key': 'key123',
        'format': 'json',
        'callback': 'x',
      };
      // Documented algorithm, spelled out: api_key, method, password, username.
      final expected = _md5(
        'api_keykey123'
        'methodauth.getMobileSession'
        'passwordpw'
        'usernamebob'
        'sec',
      );
      expect(lastfmApiSignature(params, 'sec'), expected);
    });

    test('the client sends a signed form body with format=json', () async {
      late Map<String, String> sent;
      final client = LastfmClient(
        keys: _keys,
        httpClient: MockClient((req) async {
          sent = Uri.splitQueryString(req.body);
          return http.Response(
            jsonEncode({
              'session': {'name': 'bob', 'key': 'SESSION', 'subscriber': 0},
            }),
            200,
          );
        }),
      );
      final session = await client.getMobileSession(
        username: 'bob',
        password: 'pw',
      );
      expect(session.key, 'SESSION');
      expect(session.name, 'bob');
      expect(sent['format'], 'json');
      expect(sent['method'], 'auth.getMobileSession');
      expect(sent['api_key'], 'key123');
      final sig = sent['api_sig'];
      final unsigned = Map<String, String>.from(sent)..remove('api_sig');
      expect(sig, lastfmApiSignature(unsigned, 'sec'));
    });

    test('scrobble batches use indexed parameters', () async {
      late Map<String, String> sent;
      final client = LastfmClient(
        keys: _keys,
        httpClient: MockClient((req) async {
          sent = Uri.splitQueryString(req.body);
          return http.Response('{"scrobbles":{}}', 200);
        }),
      );
      await client.scrobble(
        sessionKey: 'SK',
        items: const [
          PendingScrobble(artist: 'A', title: 'T1', timestamp: 100),
          PendingScrobble(
            artist: 'B',
            title: 'T2',
            timestamp: 200,
            album: 'Al',
            duration: 180,
          ),
        ],
      );
      expect(sent['sk'], 'SK');
      expect(sent['artist[0]'], 'A');
      expect(sent['track[0]'], 'T1');
      expect(sent['timestamp[1]'], '200');
      expect(sent['album[1]'], 'Al');
      expect(sent['duration[1]'], '180');
      expect(sent.containsKey('album[0]'), isFalse);
    });
  });

  group('errors', () {
    LastfmClient clientReplying(String body, {int status = 200}) =>
        LastfmClient(
          keys: _keys,
          httpClient: MockClient((_) async => http.Response(body, status)),
        );

    test('code 4 on sign-in is a friendly wrong-password message', () async {
      final client = clientReplying(
        '{"error":4,"message":"Authentication Failed"}',
      );
      await expectLater(
        client.getMobileSession(username: 'bob', password: 'nope'),
        throwsA(
          isA<LastfmException>()
              .having((e) => e.code, 'code', 4)
              .having(
                (e) => e.message,
                'message',
                'Wrong username or password.',
              ),
        ),
      );
    });

    test('code 9 marks the session dead', () async {
      final client = clientReplying(
        '{"error":9,"message":"Invalid session key"}',
      );
      await expectLater(
        client.scrobble(
          sessionKey: 'old',
          items: const [PendingScrobble(artist: 'A', title: 'T', timestamp: 1)],
        ),
        throwsA(
          isA<LastfmException>().having((e) => e.isSessionDead, 'dead', true),
        ),
      );
    });

    test('codes 26 and 29 get their own messages', () {
      expect(lastfmErrorMessage(26), contains('suspended'));
      expect(lastfmErrorMessage(29), contains('limiting'));
    });

    test('a dropped connection is a transient network failure', () async {
      final client = LastfmClient(
        keys: _keys,
        httpClient: MockClient((_) async => throw http.ClientException('no')),
      );
      await expectLater(
        client.love(sessionKey: 'sk', artist: 'A', title: 'T'),
        throwsA(
          isA<LastfmException>()
              .having((e) => e.network, 'network', true)
              .having((e) => e.isTransient, 'transient', true),
        ),
      );
    });
  });
}
