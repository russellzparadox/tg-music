import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:convert';

import 'package:tg_music/youtube/auth/yt_auth.dart';

void main() {
  group('cookie parsing', () {
    test('splits a Cookie header, keeps = inside values, skips junk', () {
      final map = parseCookieString(
        'SAPISID=abc; Other=x=y; ; =novalue; noequals; Empty=',
      );
      expect(map, {'SAPISID': 'abc', 'Other': 'x=y', 'Empty': ''});
    });

    test('SAPISID is preferred over __Secure-3PAPISID', () {
      final both = sapisidOf('__Secure-3PAPISID=second; SAPISID=first');
      expect(both?.name, 'SAPISID');
      expect(both?.value, 'first');

      final secureOnly = sapisidOf('__Secure-3PAPISID=second; A=1');
      expect(secureOnly?.name, '__Secure-3PAPISID');
      expect(secureOnly?.value, 'second');
    });

    test('no sign-in cookie, or an empty one, is signed out', () {
      expect(isSignedInCookie('LOGIN_INFO=1; VISITOR=2'), isFalse);
      expect(isSignedInCookie('SAPISID='), isFalse);
      expect(isSignedInCookie(''), isFalse);
      expect(isSignedInCookie('SAPISID=abc'), isTrue);
    });
  });

  group('SAPISIDHASH', () {
    // Known vector, computed outside the app with
    // sha1("1700000000 AbC123xyz_-789 https://music.youtube.com").
    test('matches the known vector', () {
      expect(
        sapisidHash(
          'AbC123xyz_-789',
          timestampSeconds: 1700000000,
        ),
        '1700000000_b994fb180751595a93c715cf97f7522eea0201a2',
      );
    });

    test('is sha1 of "ts sapisid origin", computed independently here', () {
      const sapisid = 'Q9-zz_Fake/ID';
      const ts = 1719000123;
      final expected = sha1
          .convert(utf8.encode('$ts $sapisid https://music.youtube.com'))
          .toString();
      expect(
        sapisidHash(sapisid, timestampSeconds: ts),
        '${ts}_$expected',
      );
    });

    test('the origin is part of the signed text', () {
      expect(
        sapisidHash('abc', timestampSeconds: 5),
        isNot(sapisidHash('abc', timestampSeconds: 5, origin: 'https://x')),
      );
    });
  });

  test('authHeaders carries the cookie, the hash and the fixed headers', () {
    final headers = authHeaders(
      cookie: 'SAPISID=AbC123xyz_-789; A=1',
      sapisid: 'AbC123xyz_-789',
      timestampSeconds: 1700000000,
    );
    expect(headers['Cookie'], 'SAPISID=AbC123xyz_-789; A=1');
    expect(
      headers['Authorization'],
      'SAPISIDHASH 1700000000_b994fb180751595a93c715cf97f7522eea0201a2',
    );
    expect(headers['X-Goog-AuthUser'], '0');
    expect(headers['X-Origin'], 'https://music.youtube.com');
  });

  test('credentials are built only from a sign-in cookie', () {
    expect(YtCredentials.fromCookie('A=1'), isNull);
    final creds = YtCredentials.fromCookie('SAPISID=abc; B=2');
    expect(creds?.sapisid, 'abc');
    final headers = creds!.headersAt(DateTime.fromMillisecondsSinceEpoch(
      1700000000 * 1000,
    ));
    expect(headers['Authorization']!.startsWith('SAPISIDHASH 1700000000_'), isTrue);
  });
}
