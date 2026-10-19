import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:tg_music/state/yt_account_providers.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';
import 'package:tg_music/youtube/cache/yt_cache_store.dart';

/// The cookie store in memory, for tests.
class MemoryCookieStore implements YtCookieStore {
  MemoryCookieStore([this.cookie]);

  String? cookie;
  int writes = 0;

  @override
  Future<String?> read() async => cookie;

  @override
  Future<void> write(String cookie) async {
    writes++;
    this.cookie = cookie;
  }

  @override
  Future<void> delete() async => cookie = null;
}

/// The WebView cookies in memory, for tests. [cookie] is what the WebView
/// "has" for music.youtube.com.
class FakeWebCookies implements YtWebCookies {
  FakeWebCookies([this.cookie = '']);

  String cookie;
  int clears = 0;
  final urls = <String>[];

  @override
  Future<String> cookiesFor(String url) async {
    urls.add(url);
    return cookie;
  }

  @override
  Future<void> clear() async {
    clears++;
    cookie = '';
  }
}

/// A YouTube Music cache in memory, for tests.
class MemoryYtCache implements YtCacheStore {
  final rows = <String, YtCacheEntry>{};

  @override
  Future<YtCacheEntry?> read(String key) async => rows[key];

  @override
  Future<void> write(String key, String json) async {
    rows[key] = YtCacheEntry(json: json, updatedAt: DateTime.now());
  }

  @override
  Future<void> delete(Iterable<String> keys) async {
    for (final k in keys) {
      rows.remove(k);
    }
  }
}

/// Signed-out session with in-memory storage (the default in widget tests).
YtSession signedOutTestSession() =>
    YtSession(store: MemoryCookieStore(), webCookies: FakeWebCookies());

/// Signed-in session: [cookie] is stored, so the session starts as signed in.
Future<YtSession> signedInTestSession({
  String cookie = 'SAPISID=abc123; Other=1',
  FakeWebCookies? webCookies,
}) async {
  final session = YtSession(
    store: MemoryCookieStore(cookie),
    webCookies: webCookies ?? FakeWebCookies(cookie),
  );
  await session.load();
  return session;
}

/// Provider overrides that keep YouTube widgets away from the real session
/// store and the library database.
List<Override> ytTestOverrides({YtSession? session, YtCacheStore? cache}) => [
  ytSessionProvider.overrideWithValue(session ?? signedOutTestSession()),
  ytCacheProvider.overrideWithValue(cache ?? MemoryYtCache()),
];

