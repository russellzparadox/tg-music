import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/state/yt_account_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/youtube/auth/yt_cookie_channel.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';
import 'package:tg_music/youtube/cache/yt_cache_store.dart';
import 'package:tg_music/youtube/cache/yt_cached_fetch.dart';
import 'package:tg_music/youtube/cache/yt_codec.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';

import '../support/yt_fakes.dart';

/// An API whose every request is sent and never answers.
YtMusicApi _hangingApi() => YtMusicApi(
  client: InnertubeClient(
    httpClient: MockClient((_) => Completer<http.Response>().future),
    retryDelay: Duration.zero,
    minInterval: Duration.zero,
    sleep: (_) async {},
  ),
);

/// An API whose every call fails at once, as a dead network does.
class _FailingApi extends YtMusicApi {
  _FailingApi()
    : super(
        client: InnertubeClient(
          httpClient: MockClient(
            (_) async => throw http.ClientException('no network'),
          ),
          retryDelay: Duration.zero,
          minInterval: Duration.zero,
          sleep: (_) async {},
        ),
      );
}

/// A cache whose read never answers.
class _StuckReadCache implements YtCacheStore {
  @override
  Future<YtCacheEntry?> read(String key) => Completer<YtCacheEntry?>().future;

  @override
  Future<void> write(String key, String json) async {}

  @override
  Future<void> delete(Iterable<String> keys) async {}
}

/// A cache whose write never answers.
class _StuckWriteCache extends MemoryYtCache {
  @override
  Future<void> write(String key, String json) =>
      Completer<void>().future;
}

/// A cookie store whose read never answers.
class _StuckCookieStore implements YtCookieStore {
  @override
  Future<String?> read() => Completer<String?>().future;

  @override
  Future<void> write(String cookie) async {}

  @override
  Future<void> delete() async {}
}

class _ThrowingCookieStore implements YtCookieStore {
  @override
  Future<String?> read() async => throw StateError('prefs broke');

  @override
  Future<void> write(String cookie) async {}

  @override
  Future<void> delete() async {}
}

const _feed = YtHomeFeed(
  shelves: [
    YtShelf(
      title: 'Quick picks',
      items: [YtSong(videoId: 'Kx9bT2mQe7A', title: 'Midnight Drive')],
    ),
  ],
);

const _channel = MethodChannel('com.amirhosin.tg_music/cookies');

void main() {
  group('lists never spin forever', () {
    testWidgets('a search that never answers ends in an error', (tester) async {
      final container = ProviderContainer(
        overrides: [ytApiProvider.overrideWithValue(_hangingApi())],
      );
      addTearDown(container.dispose);
      final states = <AsyncValue<YtSearchResult>>[];
      container.listen(
        ytSearchProvider(('soen', YtSearchFilter.songs)),
        (_, next) => states.add(next),
        fireImmediately: true,
      );

      await tester.pump(const Duration(seconds: 10));
      expect(states.last.isLoading, isTrue, reason: 'still waiting at 10 s');

      await tester.pump(const Duration(seconds: 30));
      expect(states.last.hasError, isTrue);
      expect(states.last.error, isA<YtException>());
      expect((states.last.error! as YtException).network, isTrue);
    });

    testWidgets('the home feed with no cache and no answer ends in an error', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          ytApiProvider.overrideWithValue(_hangingApi()),
          ...ytTestOverrides(cache: MemoryYtCache()),
        ],
      );
      addTearDown(container.dispose);
      final states = <AsyncValue<YtCachedView<YtHomeFeed>>>[];
      container.listen(
        ytHomeFeedProvider,
        (_, next) => states.add(next),
        fireImmediately: true,
      );

      await tester.pump(const Duration(seconds: 40));
      final view = states.last.value;
      expect(view, isNotNull, reason: 'the stream must emit an outcome');
      expect(view!.data, isNull);
      expect(view.error, isA<YtException>());
    });

    testWidgets('a cache that never answers does not block the fresh feed', (
      tester,
    ) async {
      final out = <YtCachedView<YtHomeFeed>>[];
      ytCachedPage<YtHomeFeed>(
        cache: _StuckReadCache(),
        key: YtCacheKeys.home(signedIn: false),
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: () async => _feed,
      ).listen(out.add);

      await tester.pump(const Duration(seconds: 6));
      expect(out, hasLength(1));
      expect(out.single.fresh, isTrue);
      expect(out.single.data?.shelves.single.title, 'Quick picks');
    });

    testWidgets('a cache write that never answers does not hold the page', (
      tester,
    ) async {
      final out = <YtCachedView<YtHomeFeed>>[];
      var done = false;
      ytCachedPage<YtHomeFeed>(
        cache: _StuckWriteCache(),
        key: YtCacheKeys.home(signedIn: false),
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: () async => _feed,
      ).listen(out.add, onDone: () => done = true);

      // The fresh page is out before the (stuck) save is attempted.
      await tester.pump();
      expect(out.single.fresh, isTrue);
      expect(out.single.data, isNotNull);

      await tester.pump(const Duration(seconds: 6));
      expect(done, isTrue, reason: 'the save gives up after its limit');
    });
  });

  group('empty cache and a failing fetch', () {
    test('the page ends in an error with no data, so Retry can show', () async {
      final views = await ytCachedPage<YtHomeFeed>(
        cache: MemoryYtCache(),
        key: YtCacheKeys.home(signedIn: false),
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: () => _FailingApi().browseHome(),
      ).toList();
      expect(views, hasLength(1));
      expect(views.single.data, isNull);
      expect(views.single.error, isA<YtException>());
    });

    test('an empty answer with no cache is data (the nothing state)', () async {
      final views = await ytCachedPage<YtHomeFeed>(
        cache: MemoryYtCache(),
        key: YtCacheKeys.home(signedIn: false),
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: () async => YtHomeFeed.empty,
        isEmpty: (f) => f.shelves.isEmpty,
      ).toList();
      expect(views.single.error, isNull);
      expect(views.single.data?.shelves, isEmpty);
    });
  });

  group('the sign-in never blocks the app', () {
    testWidgets('a cookie channel that never answers reads as signed out', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (_) => Completer<Object?>().future);
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null));

      String? cookies;
      unawaited(
        YtCookieChannel(timeout: const Duration(milliseconds: 50))
            .cookiesFor('https://music.youtube.com')
            .then((v) => cookies = v),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(cookies, '');
    });

    testWidgets('a cookie channel that throws reads as signed out', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (_) async {
        throw StateError('native side broke');
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null));

      String? cookies;
      unawaited(
        YtCookieChannel().cookiesFor('https://music.youtube.com').then(
          (v) => cookies = v,
        ),
      );
      await tester.pump();
      expect(cookies, '');
    });

    testWidgets('a session whose stored read never answers loads signed out', (
      tester,
    ) async {
      final session = YtSession(store: _StuckCookieStore());
      var loaded = false;
      unawaited(session.load().then((_) => loaded = true));
      await tester.pump(const Duration(seconds: 6));
      expect(loaded, isTrue);
      expect(session.isSignedIn, isFalse);
    });

    testWidgets('a session whose stored read throws loads signed out', (
      tester,
    ) async {
      final session = YtSession(store: _ThrowingCookieStore());
      await session.load();
      expect(session.isSignedIn, isFalse);
      expect(session.snapshot.status, YtAuthStatus.signedOut);
    });

    test('a stored sign-in cookie still signs in', () async {
      final session = YtSession(store: MemoryCookieStore('SAPISID=abc123'));
      await session.load();
      expect(session.isSignedIn, isTrue);
    });
  });
}
