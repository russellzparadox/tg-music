import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/state/network_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/yt_account_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/ui/screens/youtube/yt_home_section.dart';
import 'package:tg_music/ui/screens/youtube_settings.dart';
import 'package:tg_music/ui/widgets/youtube/yt_widgets.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';
import 'package:tg_music/youtube/cache/yt_cache_store.dart';
import 'package:tg_music/youtube/cache/yt_codec.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';

import '../support/fake_yt_api.dart';
import '../support/yt_fakes.dart';

const _feed = YtHomeFeed(
  shelves: [
    YtShelf(
      title: 'Quick picks',
      items: [
        YtSong(videoId: 'Kx9bT2mQe7A', title: 'Midnight Drive', artists: [YtRef(name: 'Nova')]),
        YtSong(videoId: 'p3Lw8QzVn0E', title: 'Harbour Lights', artists: [YtRef(name: 'Nova')]),
      ],
    ),
    YtShelf(
      title: 'Albums for you',
      items: [
        YtAlbum(browseId: 'MPREb_1', title: 'Night Lines'),
        YtArtist(browseId: 'UC1', name: 'Nova'),
        YtPlaylist(playlistId: 'PL1', title: 'Mix'),
      ],
    ),
  ],
);

/// Every call fails as a network error: the phone is offline.
class _DeadApi extends YtMusicApi {
  _DeadApi() : super(client: offlineInnertubeClient());

  int calls = 0;

  YtException get _dead =>
      const YtException(YtMessages.offline, network: true, retryable: true);

  @override
  Future<YtHomeFeed> browseHome() async {
    calls++;
    throw _dead;
  }

  @override
  Future<YtSearchResult> search(String query, {YtSearchFilter filter = YtSearchFilter.all}) async {
    calls++;
    throw _dead;
  }

  @override
  Future<YtSongsPage> likedSongs() async {
    calls++;
    throw _dead;
  }

  @override
  Future<YtAccount?> accountMenu() async {
    calls++;
    throw _dead;
  }

  @override
  Future<YtAlbumPage> browseAlbum(String browseId) async {
    calls++;
    throw _dead;
  }

  @override
  Future<void> setLiked(String videoId, {required bool liked}) async {
    calls++;
    throw _dead;
  }
}

Future<void> _pumpHome(
  WidgetTester tester, {
  required YtMusicApi api,
  YtCacheStore? cache,
  List<Override> extra = const [],
}) async {
  tester.view.physicalSize = const Size(400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...ytTestOverrides(cache: cache),
        ytApiProvider.overrideWithValue(api),
        thumbProvider.overrideWith((ref, id) async => null),
        ...extra,
      ],
      child: MaterialApp(
        theme: AppTheme.buildApple(Brightness.light),
        home: const Scaffold(
          body: SingleChildScrollView(child: YtHomeSection()),
        ),
      ),
    ),
  );
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  YtSession? session,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: ytTestOverrides(session: session),
      child: MaterialApp(
        theme: AppTheme.buildApple(Brightness.light),
        home: Scaffold(
          body: ListView(
            children: [
              YouTubeSettingsGroup(leadingFor: (_) => const Icon(Icons.abc)),
            ],
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(Diagnostics.clear);

  group('home from the saved copy', () {
    testWidgets('every network call throws: the saved home still shows, '
        'with an Offline note', (tester) async {
      final cache = MemoryYtCache();
      await cache.write(
        YtCacheKeys.home(signedIn: false),
        encodeHomeFeed(_feed),
      );
      final api = _DeadApi();

      await _pumpHome(tester, api: api, cache: cache);

      expect(api.calls, greaterThan(0), reason: 'the fetch was tried');
      expect(find.text('Quick picks'), findsOneWidget);
      expect(find.text('Midnight Drive'), findsOneWidget);
      expect(find.text('Albums for you'), findsOneWidget);
      expect(find.text('Offline: showing saved music'), findsOneWidget);
      expect(find.text("YouTube Music couldn't load"), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with nothing saved and no network: the friendly error shows',
        (tester) async {
      await _pumpHome(tester, api: _DeadApi(), cache: MemoryYtCache());
      expect(find.text("YouTube Music couldn't load"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline: songs not saved are dimmed and say so; saved songs '
        'play', (tester) async {
      final cache = MemoryYtCache();
      await cache.write(
        YtCacheKeys.home(signedIn: false),
        encodeHomeFeed(_feed),
      );
      await _pumpHome(
        tester,
        api: _DeadApi(),
        cache: cache,
        extra: [
          networkOnlineProvider.overrideWith(_Offline.new),
          ytOfflineIdsProvider.overrideWith(
            (ref) async => {'Kx9bT2mQe7A'},
          ),
        ],
      );

      // Harbour Lights (a song), Night Lines, Nova and Mix are not saved.
      expect(find.text(ytNotOfflineLabel), findsNWidgets(4));
      expect(find.text('Midnight Drive'), findsOneWidget);
      expect(find.text('Harbour Lights'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('settings: Account group', () {
    testWidgets('signed out: a sign-in row with a short explanation', (tester) async {
      await _pumpSettings(tester);
      expect(find.text('Sign in to YouTube Music'), findsOneWidget);
      expect(
        find.textContaining('liked songs, library playlists and history'),
        findsOneWidget,
      );
      expect(find.text('Sign out'), findsNothing);
    });

    testWidgets('signed in: name, sync setting and sign out', (tester) async {
      final session = await signedInTestSession();
      session.setAccount(const YtAccount(name: 'Amir Hosseini', handle: '@amir'));
      await _pumpSettings(tester, session: session);
      expect(find.text('Amir Hosseini'), findsOneWidget);
      expect(find.text('@amir'), findsOneWidget);
      expect(find.text('Sync likes with YouTube Music'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      expect(find.text('Sign in to YouTube Music'), findsNothing);
    });

    testWidgets('an expired sign-in offers Sign in again', (tester) async {
      final session = await signedInTestSession();
      session.onRejected(401);
      await _pumpSettings(tester, session: session);
      expect(find.text('Sign in again'), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
    });

    testWidgets('sign out clears the stored cookie and the WebView cookies',
        (tester) async {
      final store = MemoryCookieStore('SAPISID=abc');
      final web = FakeWebCookies('SAPISID=abc');
      final session = YtSession(store: store, webCookies: web);
      await session.load();
      await _pumpSettings(tester, session: session);

      await tester.tap(find.text('Sign out'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(store.cookie, isNull);
      expect(web.clears, 1);
      expect(find.text('Sign in to YouTube Music'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _Offline extends NetworkOnlineNotifier {
  @override
  bool build() => false;
}
