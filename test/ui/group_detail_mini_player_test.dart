import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/ui/screens/group_detail_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

import 'gesture_test_support.dart';

Track _song(int id, String title) => Track(
  id: Track.makeId(1, id),
  chatId: 1,
  messageId: id,
  fileId: id,
  remoteUniqueId: 'ru_$id',
  title: title,
  artist: 'Local Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * id),
);

/// Every network call fails: TDLib is unreachable.
class _DownTd extends Fake implements TdSender {
  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    throw Exception('no network');
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> pumpArtistPage(
    WidgetTester tester, {
    required bool playing,
    required ThemeData theme,
  }) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final songs = [_song(1, 'First Local'), _song(2, 'Second Local')];
    // The database is real I/O: it runs outside the fake clock.
    final repo = await tester.runAsync(() async {
      final r = await LibraryRepository.open(path: inMemoryDatabasePath);
      await r.upsertTracks(songs);
      return r;
    });
    addTearDown(() => tester.runAsync(() => repo!.close()));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo!),
          tdSenderProvider.overrideWithValue(_DownTd()),
          if (playing)
            ...playerOverrides(FakePlayer(), queue: songs, index: 0)
          else ...[
            playerServiceProvider.overrideWithValue(FakePlayer()),
            playerStateProvider.overrideWithValue(const PlayerSnapshot()),
          ],
        ],
        child: MaterialApp(
          theme: theme,
          home: const GroupDetailScreen(
            field: GroupField.artist,
            groupKey: 'Local Artist',
            label: 'Local Artist',
          ),
        ),
      ),
    );
    // Let the query finish on real time, then draw the result.
    // The mini player may show a song's title too, so wait for the rows.
    for (
      var i = 0;
      i < 20 && find.byType(TrackTile).evaluate().length < 2;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    await tester.pump();
  }

  final themes = <String, ThemeData>{
    'apple': AppTheme.buildApple(Brightness.light),
    'material': AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    'oneUi': AppTheme.buildOneUi(Brightness.light),
  };
  for (final entry in themes.entries) {
    testWidgets(
      '${entry.key}: artist page with a track playing shows the list and a compact mini player',
      (tester) async {
        await pumpArtistPage(tester, playing: true, theme: entry.value);

        expect(find.widgetWithText(TrackTile, 'First Local'), findsOneWidget);
        expect(find.widgetWithText(TrackTile, 'Second Local'), findsOneWidget);
        expect(find.byType(MiniPlayer), findsOneWidget);
        expect(tester.getSize(find.byType(MiniPlayer)).height, lessThan(120));
      },
    );

    testWidgets(
      '${entry.key}: artist page with nothing playing has no bottom bar space',
      (tester) async {
        await pumpArtistPage(tester, playing: false, theme: entry.value);

        expect(find.widgetWithText(TrackTile, 'First Local'), findsOneWidget);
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
