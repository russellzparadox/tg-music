import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/state/yt_account_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';
import 'package:tg_music/youtube/cache/yt_cached_fetch.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/ui/screens/youtube/yt_library_screen.dart';
import 'package:tg_music/ui/screens/youtube/yt_detail_screens.dart';
import 'package:tg_music/ui/screens/youtube/yt_search_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../support/yt_fakes.dart';

/// A YouTube API whose suggestions always fail.
class _Api extends YtMusicApi {
  _Api()
    : super(
        client: InnertubeClient(
          httpClient: MockClient((_) => Completer<http.Response>().future),
          retryDelay: Duration.zero,
          minInterval: Duration.zero,
          sleep: (_) async {},
        ),
      );

  @override
  Future<List<String>> searchSuggestions(String query) => Future.error(
    const YtException(YtMessages.offline, network: true, retryable: true),
  );
}

class _Player extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
}

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}

Future<void> _pump(
  WidgetTester tester, {
  required Widget home,
  YtSession? session,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ytApiProvider.overrideWithValue(_Api()),
        ...ytTestOverrides(session: session),
        playerServiceProvider.overrideWithValue(_Player()),
        playerSnapshotProvider.overrideWith(
          (ref) => Stream.value(const PlayerSnapshot()),
        ),
        downloadProgressProvider.overrideWith(
          (ref) => const Stream<DownloadProgress>.empty(),
        ),
        downloadsByFileProvider.overrideWith(_NoDownloads.new),
        thumbProvider.overrideWith((ref, id) async => null),
        ...overrides,
      ],
      child: MaterialApp(
        theme: AppTheme.build(ColorScheme.fromSeed(seedColor: AppTheme.seed)),
        home: home,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets(
    'a failed suggestion request says so instead of showing nothing',
    (tester) async {
      await _pump(tester, home: const YtSearchScreen());
      await tester.enterText(find.byType(TextField), 'soen');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Suggestions unavailable'), findsOneWidget);
    },
  );

  testWidgets('the search field clears with its close button', (tester) async {
    await _pump(tester, home: const YtSearchScreen());
    expect(find.byTooltip('Clear search'), findsNothing);

    await tester.enterText(find.byType(TextField), 'glass');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('Clear search'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.byTooltip('Clear search'), findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('typing a new query drops the old results', (tester) async {
    // Results come back at once so no request timeout is left pending.
    await _pump(
      tester,
      home: const YtSearchScreen(initialQuery: 'glass'),
      overrides: [
        ytSearchProvider.overrideWith(
          (ref, key) async => YtSearchResult.empty,
        ),
      ],
    );
    expect(find.byType(TabBar), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'glass a');
    await tester.pump();
    expect(find.byType(TabBar), findsNothing);
  });

  testWidgets(
    'empty library lists keep their heading and say what is missing',
    (tester) async {
      final session = await signedInTestSession();
      await _pump(
        tester,
        session: session,
        home: const YtLibraryScreen(),
        overrides: [
          ytLibraryPlaylistsProvider.overrideWith(
            (ref) => Stream.value(const YtCachedView(data: <YtPlaylist>[])),
          ),
          ytLikedSongsProvider.overrideWith(
            (ref) => Stream.value(const YtCachedView(data: <YtSong>[])),
          ),
          ytHistoryProvider.overrideWith(
            (ref) => Stream.value(const YtCachedView(data: <YtSong>[])),
          ),
        ],
      );
      expect(find.text('Library playlists'), findsOneWidget);
      expect(find.text('No playlists in your library yet'), findsOneWidget);
      expect(find.text('Liked music'), findsOneWidget);
      expect(find.text('No liked songs yet'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);
      expect(find.text('No history yet'), findsOneWidget);
    },
  );

  testWidgets('a failed album page shows the real reason, not a generic one', (
    tester,
  ) async {
    await _pump(
      tester,
      home: const YtAlbumScreen(browseId: 'MPREb_x', title: 'Album'),
      overrides: [
        ytAlbumProvider.overrideWith(
          (ref, browseId) => Future<YtAlbumPage>.error(
            const YtException(
              YtMessages.offline,
              network: true,
              retryable: true,
            ),
          ),
        ),
      ],
    );
    expect(find.text(YtMessages.offline), findsOneWidget);
    expect(find.text('Check your connection and try again.'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });
}
