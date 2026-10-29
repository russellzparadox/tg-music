import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/data/smart_playlist.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/caption_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/smart_playlist_providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/screens/smart_playlist_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

import '../../support/telegram_fixtures.dart';
import '../gesture_test_support.dart';

const _saved = SmartPlaylist(
  id: 3,
  name: 'Night mix',
  rules: [SmartLikedRule(liked: true)],
  sort: SmartSort.mostPlayed,
);

void main() {
  final tracks = [
    makeTrack('1_1', title: 'Song A'),
    makeTrack('1_2', title: 'Song B'),
  ];

  final themes = <String, ThemeData>{
    'apple': AppTheme.buildApple(Brightness.light),
    'material': AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    'oneUi': AppTheme.buildOneUi(Brightness.light),
  };

  Future<void> pumpScreen(
    WidgetTester tester, {
    required SmartPlaylist playlist,
    required ThemeData theme,
    required bool playing,
  }) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          smartPlaylistsProvider.overrideWith(
            (ref) async => [...SmartPlaylist.builtIns, _saved],
          ),
          smartPlaylistTracksProvider.overrideWith((ref, p) async => tracks),
          telegramEnabledProvider.overrideWith(TelegramOn.new),
          telegramConnectionProvider.overrideWith(TelegramConnected.new),
          libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
          trackCaptionProvider.overrideWith((ref, t) async => ''),
          if (playing)
            ...playerOverrides(FakePlayer(), queue: tracks, index: 0)
          else ...[
            playerServiceProvider.overrideWithValue(FakePlayer()),
            playerStateProvider.overrideWithValue(const PlayerSnapshot()),
          ],
        ],
        child: MaterialApp(
          theme: theme,
          home: SmartPlaylistScreen(playlist: playlist),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Every song row has its own More button; only the app bar's counts here.
  final appBarMore = find.descendant(
    of: find.byType(AppBar),
    matching: find.byTooltip('More'),
  );

  for (final entry in themes.entries) {
    testWidgets(
      '${entry.key}: a saved playlist lists its songs and has a More menu',
      (tester) async {
        await pumpScreen(
          tester,
          playlist: _saved,
          theme: entry.value,
          playing: false,
        );

        expect(find.widgetWithText(TrackTile, 'Song A'), findsOneWidget);
        expect(find.widgetWithText(TrackTile, 'Song B'), findsOneWidget);
        expect(appBarMore, findsOneWidget);
      },
    );

    testWidgets('${entry.key}: a built-in has no Edit or Delete menu', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        playlist: SmartPlaylist.builtIns.first,
        theme: entry.value,
        playing: false,
      );

      expect(find.widgetWithText(TrackTile, 'Song A'), findsOneWidget);
      expect(appBarMore, findsNothing);
    });

    testWidgets(
      '${entry.key}: the mini player shows only while something plays',
      (tester) async {
        await pumpScreen(
          tester,
          playlist: _saved,
          theme: entry.value,
          playing: true,
        );
        expect(find.byType(MiniPlayer), findsOneWidget);
        expect(tester.getSize(find.byType(MiniPlayer)).height, lessThan(120));
      },
    );

    testWidgets('${entry.key}: nothing playing leaves no bottom bar', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        playlist: _saved,
        theme: entry.value,
        playing: false,
      );
      expect(find.byType(MiniPlayer), findsNothing);
      expect(
        tester
            .widget<Scaffold>(find.byType(Scaffold).first)
            .bottomNavigationBar,
        isNull,
      );
    });
  }
}
