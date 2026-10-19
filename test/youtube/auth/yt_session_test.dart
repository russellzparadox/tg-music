import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';

import '../../support/yt_fakes.dart';

void main() {
  setUp(Diagnostics.clear);

  test('starts signed out with no stored cookie', () async {
    final session = YtSession(store: MemoryCookieStore());
    await session.load();
    expect(session.status, YtAuthStatus.signedOut);
    expect(session.credentials, isNull);
    expect(session.isSignedIn, isFalse);
  });

  test('a stored sign-in cookie starts as signed in', () async {
    final session = YtSession(store: MemoryCookieStore('SAPISID=abc'));
    await session.load();
    expect(session.status, YtAuthStatus.signedIn);
    expect(session.credentials?.sapisid, 'abc');
  });

  test('saveCookie refuses a cookie without the sign-in cookie', () async {
    final store = MemoryCookieStore();
    final session = YtSession(store: store);
    expect(await session.saveCookie('LOGIN_INFO=1'), isFalse);
    expect(store.writes, 0);
    expect(session.status, YtAuthStatus.signedOut);
  });

  test('saveCookie stores the cookie and signs in', () async {
    final store = MemoryCookieStore();
    final session = YtSession(store: store);
    final changes = <void>[];
    session.changes.listen(changes.add);

    expect(await session.saveCookie('SAPISID=abc; B=2'), isTrue);
    expect(store.cookie, 'SAPISID=abc; B=2');
    expect(session.status, YtAuthStatus.signedIn);
    await Future<void>.delayed(Duration.zero);
    expect(changes, isNotEmpty);
  });

  test('a refused request marks the session expired and keeps the cookie',
      () async {
    final store = MemoryCookieStore('SAPISID=abc');
    final session = YtSession(store: store);
    await session.load();

    session.onRejected(401);
    expect(session.status, YtAuthStatus.expired);
    expect(session.credentials, isNull, reason: 'no headers while expired');
    expect(store.cookie, 'SAPISID=abc');
    expect(
      Diagnostics.lines.any((l) => l.contains('session expired')),
      isTrue,
    );
  });

  test('a refusal while signed out changes nothing', () {
    final session = YtSession(store: MemoryCookieStore());
    session.onRejected(403);
    expect(session.status, YtAuthStatus.signedOut);
  });

  test('signing in again after expiry restores the session', () async {
    final session = YtSession(store: MemoryCookieStore('SAPISID=old'));
    await session.load();
    session.onRejected(401);
    expect(await session.saveCookie('SAPISID=new'), isTrue);
    expect(session.status, YtAuthStatus.signedIn);
    expect(session.credentials?.sapisid, 'new');
  });

  test('sign-out clears the stored cookie, the WebView and the account',
      () async {
    final store = MemoryCookieStore('SAPISID=abc');
    final web = FakeWebCookies('SAPISID=abc');
    final session = YtSession(store: store, webCookies: web);
    await session.load();
    session.setAccount(const YtAccount(name: 'Amir'));

    await session.signOut();

    expect(store.cookie, isNull);
    expect(web.clears, 1);
    expect(session.status, YtAuthStatus.signedOut);
    expect(session.snapshot.account, isNull);
    expect(session.credentials, isNull);
  });

  test('sign-out still clears the stored cookie when the WebView fails',
      () async {
    final store = MemoryCookieStore('SAPISID=abc');
    final session = YtSession(store: store, webCookies: _BrokenWeb());
    await session.load();
    await session.signOut();
    expect(store.cookie, isNull);
    expect(session.status, YtAuthStatus.signedOut);
  });

  test('log lines never contain the cookie value', () async {
    const secret = 'SAPISID=TOPSECRETVALUE123';
    final session = YtSession(store: MemoryCookieStore(), webCookies: FakeWebCookies(secret));
    await session.saveCookie(secret);
    session.onRejected(401);
    await session.signOut();
    expect(Diagnostics.text, isNot(contains('TOPSECRETVALUE123')));
    expect(Diagnostics.text, isNot(contains('SAPISID=')));
  });
}

class _BrokenWeb extends FakeWebCookies {
  @override
  Future<void> clear() async => throw StateError('webview gone');
}
