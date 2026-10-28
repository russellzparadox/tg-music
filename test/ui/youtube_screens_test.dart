import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_yt_api.dart';
import '../support/yt_fakes.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/ui/screens/youtube_settings.dart';
import 'package:tg_music/ui/screens/youtube/yt_detail_screens.dart';
import 'package:tg_music/ui/screens/youtube/yt_home_section.dart';
import 'package:tg_music/ui/screens/youtube/yt_search_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

/// Canned InnerTube answers. [failHome] makes the home feed fail.
class _FakeApi extends YtMusicApi {
  _FakeApi({this.failHome = false}) : super(client: offlineInnertubeClient());

  final bool failHome;
  int homeCalls = 0;

  static const _songs = [
    YtSong(
      videoId: 'Kx9bT2mQe7A',
      title: 'Midnight Drive',
      artists: [YtRef(name: 'Nova')],
      album: YtRef(name: 'Night Lines'),
      durationMs: 215000,
    ),
    YtSong(
      videoId: 'p3Lw8QzVn0E',
      title: 'Harbour Lights',
      artists: [YtRef(name: 'Nova')],
      durationMs: 190000,
    ),
  ];

  @override
  Future<YtHomeFeed> browseHome() async {
    homeCalls++;
    if (failHome) {
      throw YtException(YtMessages.offline, network: true, retryable: true);
    }
    return const YtHomeFeed(
      shelves: [
        YtShelf(title: 'Quick picks', items: _songs),
        YtShelf(
          title: 'Albums for you',
          items: [
            YtAlbum(
              browseId: 'MPREb_1',
              title: 'Night Lines',
              artists: [YtRef(name: 'Nova')],
            ),
          ],
        ),
      ],
    );
  }

  @override
  Future<YtSearchResult> search(
    String query, {
    YtSearchFilter filter = YtSearchFilter.all,
  }) async => const YtSearchResult(
    songs: _songs,
    albums: [YtAlbum(browseId: 'MPREb_1', title: 'Night Lines')],
    artists: [YtArtist(browseId: 'UC1', name: 'Nova')],
    playlists: [YtPlaylist(playlistId: 'PL1', title: 'Night mix')],
  );

  @override
  Future<List<String>> searchSuggestions(String query) async => [
    'night drive',
    'night lines',
  ];

  @override
  Future<YtAlbumPage> browseAlbum(String browseId) async => const YtAlbumPage(
    album: YtAlbum(
      browseId: 'MPREb_1',
      title: 'Night Lines',
      artists: [YtRef(name: 'Nova')],
      year: '2025',
    ),
    songs: _songs,
  );

  @override
  Future<YtArtistPage> browseArtist(String browseId) async =>
      const YtArtistPage(
        artist: YtArtist(
          browseId: 'UC1',
          name: 'Nova',
          subtitle: '1M subscribers',
        ),
        shelves: [
          YtShelf(title: 'Top songs', items: _songs),
          YtShelf(
            title: 'Albums',
            items: [YtAlbum(browseId: 'MPREb_1', title: 'Night Lines')],
          ),
        ],
      );

  @override
  Future<YtPlaylistPage> browsePlaylist(String playlistId) async =>
      const YtPlaylistPage(
        playlist: YtPlaylist(
          playlistId: 'PL1',
          title: 'Night mix',
          author: 'Someone',
          songCount: 2,
        ),
        songs: _songs,
      );
}

class _Player extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();

  @override
  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {}
}

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}

class _Off extends YouTubeEnabledNotifier {
  @override
  bool build() => false;
}

enum _Style { apple, oneUi, material }

ThemeData _theme(_Style style) => switch (style) {
  _Style.apple => AppTheme.buildApple(Brightness.light),
  _Style.oneUi => AppTheme.buildOneUi(Brightness.light),
  _Style.material => AppTheme.build(
    ColorScheme.fromSeed(seedColor: AppTheme.seed),
  ),
};

Future<void> _pump(
  WidgetTester tester, {
  required _Style style,
  required Widget home,
  required _FakeApi api,
  List<Override> extra = const [],
}) async {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ytApiProvider.overrideWithValue(api),
        ...ytTestOverrides(),
        playerServiceProvider.overrideWithValue(_Player()),
        playerSnapshotProvider.overrideWith(
          (ref) => Stream.value(const PlayerSnapshot()),
        ),
        downloadProgressProvider.overrideWith(
          (ref) => const Stream<DownloadProgress>.empty(),
        ),
        downloadsByFileProvider.overrideWith(_NoDownloads.new),
        thumbProvider.overrideWith((ref, id) async => null),
        ...extra,
      ],
      child: MaterialApp(theme: _theme(style), home: home),
    ),
  );
  // Settle the first frames without waiting on endless animations.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

const _styles = {
  _Style.apple: 'Apple',
  _Style.material: 'Material',
  _Style.oneUi: 'One UI',
};

void main() {
  for (final entry in _styles.entries) {
    final style = entry.key;
    final name = entry.value;

    group('$name style', () {
      testWidgets('search shows suggestions, then the four result tabs', (
        tester,
      ) async {
        final api = _FakeApi();
        await _pump(
          tester,
          style: style,
          api: api,
          home: const YtSearchScreen(),
        );

        // Suggestions while typing (debounced).
        await tester.enterText(find.byType(TextField), 'night');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.text('night drive'), findsOneWidget);

        // Submitting shows the tabs and the songs.
        await tester.testTextInput.receiveAction(TextInputAction.search);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('Songs'), findsOneWidget);
        expect(find.text('Albums'), findsOneWidget);
        expect(find.text('Artists'), findsOneWidget);
        expect(find.text('Playlists'), findsOneWidget);
        expect(find.byType(TrackTile), findsNWidgets(2));
        expect(find.text('Midnight Drive'), findsOneWidget);
      });

      testWidgets('album page shows its header and songs', (tester) async {
        await _pump(
          tester,
          style: style,
          api: _FakeApi(),
          home: const YtAlbumScreen(browseId: 'MPREb_1', title: 'Night Lines'),
        );
        expect(find.text('Night Lines'), findsWidgets);
        expect(find.text('Midnight Drive'), findsOneWidget);
        expect(find.byType(TrackTile), findsNWidgets(2));
      });

      testWidgets('artist page shows top songs and album shelves', (
        tester,
      ) async {
        await _pump(
          tester,
          style: style,
          api: _FakeApi(),
          home: const YtArtistScreen(browseId: 'UC1', name: 'Nova'),
        );
        expect(find.text('Nova'), findsWidgets);
        expect(find.text('Top songs'), findsOneWidget);
        expect(find.text('Albums'), findsOneWidget);
        expect(find.text('Harbour Lights'), findsOneWidget);
      });

      testWidgets('playlist page shows its songs', (tester) async {
        await _pump(
          tester,
          style: style,
          api: _FakeApi(),
          home: const YtPlaylistScreen(playlistId: 'PL1', title: 'Night mix'),
        );
        expect(find.text('Night mix'), findsWidgets);
        expect(find.byType(TrackTile), findsNWidgets(2));
      });

      testWidgets('home section shows the shelves', (tester) async {
        await _pump(
          tester,
          style: style,
          api: _FakeApi(),
          home: const Scaffold(
            body: SingleChildScrollView(child: YtHomeSection()),
          ),
        );
        expect(find.text('YouTube Music'), findsOneWidget);
        expect(find.text('Quick picks'), findsOneWidget);
        expect(find.text('Albums for you'), findsOneWidget);
        expect(find.text('Night Lines'), findsWidgets);
      });

      testWidgets('a failed home feed says so and offers Retry', (
        tester,
      ) async {
        final api = _FakeApi(failHome: true);
        await _pump(
          tester,
          style: style,
          api: api,
          home: const Scaffold(
            body: SingleChildScrollView(child: YtHomeSection()),
          ),
        );
        expect(find.text("YouTube Music couldn't load"), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        final before = api.homeCalls;
        await tester.tap(find.text('Retry'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(api.homeCalls, greaterThan(before));
      });

      testWidgets('with YouTube Music off, the home section shows nothing', (
        tester,
      ) async {
        final api = _FakeApi();
        await _pump(
          tester,
          style: style,
          api: api,
          home: const Scaffold(
            body: SingleChildScrollView(child: YtHomeSection()),
          ),
          extra: [youTubeEnabledProvider.overrideWith(_Off.new)],
        );
        expect(find.text('YouTube Music'), findsNothing);
        expect(find.text('Quick picks'), findsNothing);
        expect(find.text('Songs, albums, artists'), findsNothing);
        expect(api.homeCalls, 0, reason: 'nothing is fetched while off');
      });
    });
  }

  Future<void> pumpSettings(WidgetTester tester, List<Override> extra) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...ytTestOverrides(), ...extra],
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
    await tester.pump();
  }

  // The main switch is titled "Use YouTube Music" (no group header, SET-15).
  bool hasText(String text) => find
      .byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').toLowerCase() == text.toLowerCase(),
      )
      .evaluate()
      .isNotEmpty;

  testWidgets(
    'settings with YouTube Music on shows the autoplay and cache rows',
    (tester) async {
      await pumpSettings(tester, const []);
      expect(hasText('Use YouTube Music'), isTrue);
      expect(find.text('Autoplay similar songs'), findsOneWidget);
      expect(find.text('Clear saved YouTube streams'), findsOneWidget);
    },
  );

  testWidgets('settings with YouTube Music off keeps only the switch', (
    tester,
  ) async {
    await pumpSettings(tester, [youTubeEnabledProvider.overrideWith(_Off.new)]);
    expect(hasText('Use YouTube Music'), isTrue);
    expect(find.text('Autoplay similar songs'), findsNothing);
    expect(find.text('Clear saved YouTube streams'), findsNothing);
  });
}
