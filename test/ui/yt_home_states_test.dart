import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tg_music/ui/widgets/expressive_loader.dart';
import 'package:tg_music/ui/widgets/list_skeleton.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/ui/screens/youtube/yt_home_section.dart';
import 'package:tg_music/ui/screens/youtube/yt_search_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../support/yt_fakes.dart';

/// Home and search answers: [homeAnswer] is what browseHome returns (or
/// throws), [hang] makes every call never answer.
class _Api extends YtMusicApi {
  _Api({this.homeAnswer, this.hang = false})
    : super(
        client: InnertubeClient(
          httpClient: MockClient((_) => Completer<http.Response>().future),
          retryDelay: Duration.zero,
          minInterval: Duration.zero,
          sleep: (_) async {},
        ),
      );

  final YtHomeFeed? homeAnswer;
  final bool hang;

  @override
  Future<YtHomeFeed> browseHome() async {
    if (hang) return Completer<YtHomeFeed>().future;
    final answer = homeAnswer;
    if (answer == null) {
      throw const YtException(
        YtMessages.offline,
        network: true,
        retryable: true,
      );
    }
    return answer;
  }

  @override
  Future<YtSearchResult> search(
    String query, {
    YtSearchFilter filter = YtSearchFilter.all,
  }) {
    if (hang) return Completer<YtSearchResult>().future;
    return Future.value(YtSearchResult.empty);
  }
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
  required _Api api,
  required Widget home,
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
      ],
      child: MaterialApp(
        theme: AppTheme.build(ColorScheme.fromSeed(seedColor: AppTheme.seed)),
        home: home,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

const _home = Scaffold(body: SingleChildScrollView(child: YtHomeSection()));

void main() {
  testWidgets(
    'a home feed that answers with no shelves says it returned nothing',
    (tester) async {
      await _pump(
        tester,
        api: _Api(homeAnswer: YtHomeFeed.empty),
        home: _home,
      );
      expect(find.text('YouTube returned nothing'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.byType(ExpressiveLoader), findsNothing);
    },
  );

  testWidgets('a home feed with a dead network shows the reason and Retry', (
    tester,
  ) async {
    await _pump(tester, api: _Api(), home: _home);
    expect(find.text("YouTube Music couldn't load"), findsOneWidget);
    expect(find.text(YtMessages.offline), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets(
    'a home feed that never answers ends in the error, within the limit',
    (tester) async {
      await _pump(tester, api: _Api(hang: true), home: _home);
      // Still loading before the limit: the loader is the honest state.
      expect(find.byType(ExpressiveLoader), findsOneWidget);

      await tester.pump(const Duration(seconds: 40));
      expect(find.text("YouTube Music couldn't load"), findsOneWidget);
      expect(find.text(YtMessages.timeout), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.byType(ExpressiveLoader), findsNothing);
    },
  );

  testWidgets('a search that never answers ends in an error with Retry', (
    tester,
  ) async {
    await _pump(
      tester,
      api: _Api(hang: true),
      home: const YtSearchScreen(initialQuery: 'soen'),
    );
    expect(find.byType(ListSkeleton), findsOneWidget);

    await tester.pump(const Duration(seconds: 40));
    expect(find.text("YouTube Music couldn't load"), findsOneWidget);
    expect(find.text(YtMessages.timeout), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(ListSkeleton), findsNothing);
  });

  testWidgets('a search with no matches says so, not that it failed', (
    tester,
  ) async {
    await _pump(
      tester,
      api: _Api(),
      home: const YtSearchScreen(initialQuery: 'zzzz'),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('No results'), findsOneWidget);
  });
}
