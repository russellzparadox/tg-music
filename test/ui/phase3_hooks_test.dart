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
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/state/cover_loader_providers.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/state/effects_providers.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/ui/screens/backup_screen.dart';
import 'package:tg_music/ui/screens/chats_screen.dart';
import 'package:tg_music/ui/screens/history_screen.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/screens/recycle_bin_screen.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';
import 'package:tg_music/ui/screens/stats_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/selection_bar.dart';

import 'gesture_test_support.dart';

Track _song(String id, String title) => Track(
  id: id,
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-$id',
  title: title,
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: const Duration(minutes: 3, seconds: 5),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime(2024),
);

final _songs = [_song('1_1', 'First Song'), _song('1_2', 'Second Song')];

/// Overrides for the Home shell and Settings: lists hold [songs], nothing
/// touches the database, TDLib or preferences.
List<Override> _fakeLibrary({List<Track> songs = const []}) => [
  telegramEnabledProvider.overrideWith(TelegramOn.new),
  telegramConnectionProvider.overrideWith(TelegramConnected.new),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
  sourceChatsProvider.overrideWith((ref) async => const <SourceChat>[]),
  libraryTracksProvider.overrideWith((ref, LibraryQuery query) async => songs),
  groupListProvider.overrideWith(
    (ref, GroupField field) async => const <LibraryGroup>[],
  ),
  activeSyncProvider.overrideWithValue(null),
  activeDownloadProvider.overrideWithValue(null),
  downloadsByFileProvider.overrideWith(_NoDownloads.new),
  eqSettingsProvider.overrideWith((ref) => const Stream.empty()),
  fadeLengthProvider.overrideWith((ref) => const Stream.empty()),
  downloadAheadProvider.overrideWith((ref) => const Stream.empty()),
];

/// A phone-sized app. [textScale] applies the system font scale.
Widget _app(
  Widget home, {
  List<Override> overrides = const [],
  List<Track>? songs,
  double textScale = 1,
}) => ProviderScope(
  overrides: [
    ..._fakeLibrary(songs: songs ?? _songs),
    // Settings watches cover progress; these tests have no Telegram client.
    coverLoadProgressProvider.overrideWith(
      (ref) => Stream.value(const CoverLoadProgress()),
    ),
    ...overrides,
  ],
  child: MaterialApp(
    theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  ),
);

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _openSongs(WidgetTester tester) async {
  final bar = find.byType(FloatingTabBar);
  await tester.tap(find.descendant(of: bar, matching: find.text('Songs')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home is the first tab and library search is on every tab', (
    tester,
  ) async {
    _phoneSize(tester);
    await tester.pumpWidget(_app(const HomeScreen()));
    await tester.pumpAndSettle();

    final bar = find.byType(FloatingTabBar);
    expect(tester.widget<FloatingTabBar>(bar).index, 0);
    expect(find.text('Search library'), findsOneWidget);

    await _openSongs(tester);
    expect(tester.widget<FloatingTabBar>(bar).index, 1);
    expect(find.text('Search library'), findsOneWidget);
  });

  testWidgets('Settings Chats row opens ChatsScreen', (tester) async {
    // Wider than a phone: ChatsTab's existing button row overflows at 360 dp
    // (chats_tab.dart is outside this package).
    tester.view.physicalSize = const Size(600 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const SettingsScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Synced chats'));
    await tester.pumpAndSettle();

    expect(find.byType(ChatsScreen), findsOneWidget);
    expect(find.text('Chats'), findsWidgets);
  });

  testWidgets('empty Songs tab offers Choose chats', (tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(_app(const HomeScreen(), songs: const []));
    await tester.pumpAndSettle();
    await _openSongs(tester);

    expect(find.text('No songs yet'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Choose chats'), findsOneWidget);
  });

  testWidgets('Settings shows the new groups and each row opens its screen', (
    tester,
  ) async {
    _phoneSize(tester);
    Future<void> openSettings() async {
      // Clear first so the page (and its scroll position) is rebuilt.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(const SettingsScreen()));
      await tester.pumpAndSettle();
    }

    await openSettings();
    for (final label in [
      'Player background',
      'Pure black theme',
      'Listening stats',
      'Play history',
      'Backup and restore',
      'Recycle bin',
      'Allow deleting songs from Telegram chats',
    ]) {
      await tester.scrollUntilVisible(
        find.text(label),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
    }

    // Each row gets a fresh page so scroll position does not carry over.
    Future<void> tapRow(String label) async {
      await openSettings();
      await tester.scrollUntilVisible(
        find.text(label),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tapRow('Listening stats');
    expect(find.byType(StatsScreen), findsOneWidget);

    await tapRow('Play history');
    expect(find.byType(HistoryScreen), findsOneWidget);

    await tapRow('Backup and restore');
    expect(find.byType(BackupScreen), findsOneWidget);

    await tapRow('Recycle bin');
    expect(find.byType(RecycleBinScreen), findsOneWidget);

    await tapRow('Player background');
    expect(find.byType(SimpleDialog), findsOneWidget);
    await tester.tap(find.text('Blur'));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsNothing);
  });

  testWidgets('Pure black switch writes the black theme preference', (
    tester,
  ) async {
    // The switch only works in dark mode (SET-20), so run it there.
    _phoneSize(tester);
    final container = ProviderContainer(overrides: _fakeLibrary());
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.dark)),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(blackThemeProvider), isFalse);
    await revealSetting(tester, find.text('Pure black theme'));
    final tile = find.widgetWithText(SwitchListTile, 'Pure black theme');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(container.read(blackThemeProvider), isTrue);
  });

  testWidgets('long press starts selection and the back key clears it first', (
    tester,
  ) async {
    _phoneSize(tester);
    await tester.pumpWidget(_app(const HomeScreen()));
    await tester.pumpAndSettle();
    await _openSongs(tester);

    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(find.byType(SelectionTopBar), findsNothing);

    await tester.longPress(find.text('First Song'));
    await tester.pumpAndSettle();

    // The title row is replaced by the selection bar; the first row carries a
    // checked badge and the other row an empty one.
    expect(find.byType(SelectionTopBar), findsOneWidget);
    expect(find.byTooltip('Settings'), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.circle_outlined), findsOneWidget);

    // Back clears the selection instead of leaving the screen.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SelectionTopBar), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.byTooltip('Settings'), findsOneWidget);
  });

  testWidgets('tapping the last selected row ends selection', (tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(_app(const HomeScreen()));
    await tester.pumpAndSettle();
    await _openSongs(tester);

    await tester.longPress(find.text('Second Song'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionTopBar), findsOneWidget);

    await tester.tap(find.text('Second Song'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionTopBar), findsNothing);
    expect(find.byTooltip('Settings'), findsOneWidget);
  });

  testWidgets('Now Playing shows the playback tuning button', (tester) async {
    _phoneSize(tester);
    final player = FakePlayer();
    await tester.pumpWidget(
      ProviderScope(
        overrides: playerOverrides(player),
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: const NowPlayingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Playback speed and tuning'), findsOneWidget);
    await tester.tap(find.byTooltip('Playback speed and tuning'));
    await tester.pumpAndSettle();
    expect(find.text('Playback tuning'), findsOneWidget);
  });

  testWidgets('Home and Settings fit at 360 dp and text scale 1.3', (
    tester,
  ) async {
    _phoneSize(tester);
    await tester.pumpWidget(_app(const HomeScreen(), textScale: 1.3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(_app(const SettingsScreen(), textScale: 1.3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Now Playing fits at 360 dp and text scale 1.3', (tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: playerOverrides(FakePlayer()),
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const NowPlayingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}

/// Settings is a lazy list: scroll the row into the built range first.
Future<void> revealSetting(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}
