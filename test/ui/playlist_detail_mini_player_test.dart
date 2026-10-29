import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/playlist_providers.dart';
import 'package:tg_music/state/caption_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/screens/playlist_detail_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

import '../support/telegram_fixtures.dart';
import 'gesture_test_support.dart';

Track _track(String id, String title) => makeTrack(id, title: title);

void main() {
  final tracks = [_track('1_1', 'Song A'), _track('1_2', 'Song B')];

  final themes = <String, ThemeData>{
    'apple': AppTheme.buildApple(Brightness.light),
    'material': AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    'oneUi': AppTheme.buildOneUi(Brightness.light),
  };

  Future<void> pumpPlaylist(
    WidgetTester tester, {
    required bool playing,
    required ThemeData theme,
  }) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playlistTracksProvider.overrideWith((ref, id) async => tracks),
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
          home: const PlaylistDetailScreen(playlistId: 1, name: 'Mix'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final entry in themes.entries) {
    testWidgets(
      '${entry.key}: playlist with a track playing shows the list and a compact mini player',
      (tester) async {
        await pumpPlaylist(tester, playing: true, theme: entry.value);

        expect(find.widgetWithText(TrackTile, 'Song A'), findsOneWidget);
        expect(find.widgetWithText(TrackTile, 'Song B'), findsOneWidget);
        expect(find.byType(MiniPlayer), findsOneWidget);
        expect(tester.getSize(find.byType(MiniPlayer)).height, lessThan(120));
      },
    );

    testWidgets(
      '${entry.key}: playlist with nothing playing has no bottom bar space',
      (tester) async {
        await pumpPlaylist(tester, playing: false, theme: entry.value);

        expect(find.widgetWithText(TrackTile, 'Song A'), findsOneWidget);
        expect(find.byType(MiniPlayer), findsNothing);
        expect(
          tester
              .widget<Scaffold>(find.byType(Scaffold).first)
              .bottomNavigationBar,
          isNull,
        );
      },
    );
  }
}
