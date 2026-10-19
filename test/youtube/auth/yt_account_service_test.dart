import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/youtube/auth/yt_account_service.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';
import 'package:tg_music/youtube/cache/yt_cache_store.dart';
import 'package:tg_music/youtube/cache/yt_codec.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';

import '../../support/yt_fakes.dart';
import '../fixture_loader.dart';

class _Sent {
  _Sent(this.request);

  final http.Request request;
  String get endpoint => request.url.pathSegments.last;
  Map<String, dynamic> get body =>
      jsonDecode(request.body) as Map<String, dynamic>;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(Diagnostics.clear);

  late List<_Sent> sent;
  late LibraryRepository repo;
  late MemoryYtCache cache;

  /// Answers by endpoint; [answer] returns the response for a request.
  YtMusicApi apiWith(
    http.Response Function(_Sent sent) answer, {
    YtSession? auth,
  }) {
    sent = [];
    return YtMusicApi(
      client: InnertubeClient(
        httpClient: MockClient((request) async {
          final s = _Sent(request);
          sent.add(s);
          return answer(s);
        }),
        minInterval: Duration.zero,
        retryDelay: Duration.zero,
        sleep: (_) async {},
        auth: auth,
      ),
    );
  }

  http.Response ok(Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    200,
    headers: {'content-type': 'application/json'},
  );

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    cache = MemoryYtCache();
  });

  tearDown(() => repo.close());

  YtAccountService service(
    YtMusicApi api,
    YtSession session, {
    bool syncLikes = true,
  }) => YtAccountService(
    api: api,
    session: session,
    cache: cache,
    repo: repo,
    syncLikes: () => syncLikes,
  );

  test('liking a song sends like/like with the video id, while signed in',
      () async {
    final session = await signedInTestSession();
    final api = apiWith((_) => ok({'responseContext': {}}), auth: session);

    await service(api, session).pushLike('Kx9bT2mQe7A', liked: true);

    expect(sent.single.endpoint, 'like');
    expect(sent.single.request.url.path, endsWith('/like/like'));
    expect(sent.single.body['target'], {'videoId': 'Kx9bT2mQe7A'});
    expect(sent.single.request.headers['Authorization'], startsWith('SAPISIDHASH '));
  });

  test('unliking sends like/removelike with the same body', () async {
    final session = await signedInTestSession();
    final api = apiWith((_) => ok({}), auth: session);

    await service(api, session).pushLike('Kx9bT2mQe7A', liked: false);

    expect(sent.single.request.url.path, endsWith('/like/removelike'));
    expect(sent.single.body['target'], {'videoId': 'Kx9bT2mQe7A'});
  });

  test('no like is sent when the setting is off or the user is signed out',
      () async {
    final session = await signedInTestSession();
    final api = apiWith((_) => ok({}), auth: session);
    await service(api, session, syncLikes: false)
        .pushLike('Kx9bT2mQe7A', liked: true);
    expect(sent, isEmpty);

    final signedOut = signedOutTestSession();
    final api2 = apiWith((_) => ok({}), auth: signedOut);
    await service(api2, signedOut).pushLike('Kx9bT2mQe7A', liked: true);
    expect(sent, isEmpty);
  });

  test('a failed like is logged and never thrown', () async {
    final session = await signedInTestSession();
    final api = apiWith((_) => http.Response('{}', 500), auth: session);

    await service(api, session).pushLike('Kx9bT2mQe7A', liked: true);

    expect(Diagnostics.text, contains('like sync failed'));
  });

  test('pulling liked music marks those songs as favourites in the app',
      () async {
    final session = await signedInTestSession();
    final api = apiWith((s) {
      if (s.endpoint == 'browse' && s.body['browseId'] == 'FEmusic_liked_videos') {
        return ok(loadYtFixture('browse_liked.json') as Object);
      }
      return ok({'responseContext': {}}); // the next page is empty
    }, auth: session);

    final marked = await service(api, session).pullLikes();

    expect(marked, 2);
    final first = await repo.trackById(Track.makeYoutubeId('Kx9bT2mQe7A'));
    expect(first, isNotNull);
    expect(first!.favorite, isTrue);
    expect(first.isYoutube, isTrue);
    final rows = await repo.database.rawQuery(
      "SELECT in_library FROM tracks WHERE id = 'yt_p3Lw8QzVn0E'",
    );
    expect(rows.single['in_library'], 1, reason: 'liked songs join the library');
  });

  test('pulling does not touch the account when the setting is off', () async {
    final session = await signedInTestSession();
    final api = apiWith((_) => ok({}), auth: session);
    expect(await service(api, session, syncLikes: false).pullLikes(), 0);
    expect(sent, isEmpty);
  });

  test('refreshing the account stores it; the next start shows it at once',
      () async {
    final session = await signedInTestSession();
    final api = apiWith(
      (_) => ok(loadYtFixture('account_menu.json') as Object),
      auth: session,
    );
    await service(api, session).refreshAccount();
    expect(session.snapshot.account?.name, 'Amir Hosseini');
    expect(sent.single.endpoint, 'account_menu');

    // A new app start: the same cache, no network yet.
    final next = await signedInTestSession();
    await service(apiWith((_) => ok({}), auth: next), next).loadCachedAccount();
    expect(next.snapshot.account?.handle, '@amirhosseini');
    expect(sent, isEmpty, reason: 'loading the cache makes no request');
  });

  test('sign-out clears the account pages from the cache', () async {
    final session = await signedInTestSession();
    cache.rows[YtCacheKeys.likedSongs] =
        YtCacheEntry(json: '{}', updatedAt: DateTime(2026));
    cache.rows[YtCacheKeys.home(signedIn: true)] =
        YtCacheEntry(json: '{}', updatedAt: DateTime(2026));
    cache.rows[YtCacheKeys.home(signedIn: false)] =
        YtCacheEntry(json: '{}', updatedAt: DateTime(2026));

    await service(apiWith((_) => ok({}), auth: session), session)
        .clearAccountCache();

    expect(cache.rows.containsKey(YtCacheKeys.likedSongs), isFalse);
    expect(cache.rows.containsKey(YtCacheKeys.home(signedIn: true)), isFalse);
    expect(
      cache.rows.containsKey(YtCacheKeys.home(signedIn: false)),
      isTrue,
      reason: 'the anonymous feed is not the account\'s',
    );
  });

  test('the codec keeps account data intact', () {
    const account = YtAccount(name: 'A', handle: '@a', avatarUrl: 'https://x/y');
    expect(decodeAccount(encodeAccount(account)), account);
    expect(decodeAccount('not json'), isNull);
  });
}
