import 'package:flutter/material.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

import '../support/telegram_fixtures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/widgets/floating_tab_bar.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/track_actions.dart';

final _track = Track(
  id: '1_2',
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-1',
  title: 'Fake Song',
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: const Duration(minutes: 3, seconds: 5),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'fake.mp3',
  dateAdded: DateTime(2024),
);

/// Overrides every provider the Home shell reads so no database or TDLib is
/// needed. Lists are empty; only the chrome and the hook rows are under test.
List<Override> _fakeLibrary() => [
  telegramEnabledProvider.overrideWith(TelegramOn.new),
  telegramConnectionProvider.overrideWith(TelegramConnected.new),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
  sourceChatsProvider.overrideWith((ref) async => const <SourceChat>[]),
  libraryTracksProvider.overrideWith(
    (ref, LibraryQuery query) async => const <Track>[],
  ),
  groupListProvider.overrideWith(
    (ref, GroupField field) async => const <LibraryGroup>[],
  ),
  activeSyncProvider.overrideWithValue(null),
  activeDownloadProvider.overrideWithValue(null),
  downloadsByFileProvider.overrideWith(_NoDownloads.new),
];

Widget _app(Widget home) => ProviderScope(
  overrides: _fakeLibrary(),
  child: MaterialApp(
    theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    home: home,
  ),
);

void main() {
  testWidgets(
    'Home has five destinations: Home, Songs, Artists, Albums, Playlists',
    (tester) async {
      tester.view.physicalSize = const Size(360 * 3, 800 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_app(const HomeScreen()));
      await tester.pumpAndSettle();

      final bar = find.byType(FloatingTabBar);
      expect(
        find.descendant(of: bar, matching: find.byType(InkResponse)),
        findsNWidgets(5),
      );
      for (final label in ['Home', 'Songs', 'Artists', 'Albums', 'Playlists']) {
        expect(
          find.descendant(of: bar, matching: find.text(label)),
          findsOneWidget,
        );
      }
      // Chats moved to Settings; Genres stays inside Albums.
      expect(
        find.descendant(of: bar, matching: find.text('Chats')),
        findsNothing,
      );
      expect(
        find.descendant(of: bar, matching: find.text('Genres')),
        findsNothing,
      );
    },
  );

  testWidgets('Albums tab segments between albums and genres', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(const HomeScreen()));
    await tester.pumpAndSettle();

    final bar = find.byType(FloatingTabBar);
    await tester.tap(find.descendant(of: bar, matching: find.text('Albums')));
    await tester.pumpAndSettle();

    final segmented = find.byWidgetPredicate((w) => w is SegmentedButton);
    expect(segmented, findsWidgets);
    expect(
      find.descendant(of: segmented, matching: find.text('Albums')),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: segmented, matching: find.text('Genres')),
    );
    await tester.pumpAndSettle();

    // The genres segment keeps its own Genres / Years toggle.
    expect(
      find.descendant(of: segmented, matching: find.text('Years')),
      findsOneWidget,
    );
  });

  testWidgets('track actions sheet lists playlist, export and lyrics rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeLibrary(),
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: Builder(
            builder: (context) => Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showTrackActions(context, ref, _track),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Add to playlist'), findsOneWidget);
    expect(find.text('Export to phone storage'), findsOneWidget);
    expect(find.text('Download songs first'), findsOneWidget);
    expect(find.text('Lyrics'), findsOneWidget);

    // The sheet scrolls on short screens; bring the row into view first.
    await tester.ensureVisible(find.text('Lyrics'));
    await tester.tap(find.text('Lyrics'));
    await tester.pumpAndSettle();
    expect(find.byType(LyricsScreen), findsOneWidget);
  });
}

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}
