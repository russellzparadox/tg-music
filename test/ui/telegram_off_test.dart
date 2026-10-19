import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/cover_loader_providers.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/state/effects_providers.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/state/home_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/telegram/auth_service.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/screens/login_screen.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../support/fake_yt_api.dart';
import '../support/telegram_fixtures.dart';

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}

class _FakePlayer extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();

  @override
  Stream<PlayerSnapshot> get snapshots => const Stream.empty();

  @override
  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {}

  @override
  set stopAfterCurrentTrack(bool value) {}
}

/// Records what Telegram work the switch asked to stop or resume.
class _RecordingControl implements TelegramControl {
  final calls = <String>[];

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> resume() async => calls.add('resume');
}

/// An empty library with the rest of the Home and Settings providers quiet.
List<Override> _empty() => [
  playerServiceProvider.overrideWithValue(_FakePlayer()),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  playerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
  libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
  libraryTracksProvider.overrideWith(
    (ref, LibraryQuery q) async => const <Track>[],
  ),
  groupListProvider.overrideWith(
    (ref, GroupField f) async => const <LibraryGroup>[],
  ),
  activeSyncProvider.overrideWithValue(null),
  activeDownloadProvider.overrideWithValue(null),
  ytApiProvider.overrideWithValue(FakeYtMusicApi()),
  downloadsByFileProvider.overrideWith(_NoDownloads.new),
  eqSettingsProvider.overrideWith((ref) => const Stream.empty()),
  fadeLengthProvider.overrideWith((ref) => const Stream.empty()),
  downloadAheadProvider.overrideWith((ref) => const Stream.empty()),
  coverLoadProgressProvider.overrideWith(
    (ref) => Stream.value(const CoverLoadProgress()),
  ),
  quickPicksProvider.overrideWith((ref) async => const <Track>[]),
  recentlyPlayedProvider.overrideWith((ref) async => const <Track>[]),
  mostPlayedProvider.overrideWith((ref) async => const <Track>[]),
  forgottenFavoritesProvider.overrideWith((ref) async => const <Track>[]),
  recentlyAddedProvider.overrideWith((ref) async => const <Track>[]),
  thumbProvider.overrideWith((ref, id) async => null),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  // Apple, Material and One UI themes.
  for (final entry in {
    'Apple': () => AppTheme.buildApple(Brightness.light),
    'Material': () => AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    'One UI': () => AppTheme.buildOneUi(Brightness.light),
  }.entries) {
    testWidgets(
      'Telegram off: Home empty state offers the three sources (${entry.key})',
      (tester) async {
        _phone(tester);
        SharedPreferences.setMockInitialValues({youtubeEnabledKey: true});
        final prefs = await tester.runAsync(
          SharedPreferences.getInstance,
        ) as SharedPreferences;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ..._empty(),
              sharedPreferencesProvider.overrideWithValue(prefs),
              telegramEnabledProvider.overrideWith(TelegramOff.new),
            ],
            child: MaterialApp(theme: entry.value(), home: const HomeScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('No songs yet'), findsOneWidget);
        expect(find.text('Scan music on this phone'), findsOneWidget);
        expect(find.text('Connect Telegram'), findsOneWidget);
        expect(find.text('Explore YouTube Music'), findsOneWidget);
        expect(find.text('Choose chats'), findsNothing);
      },
    );
  }

  testWidgets(
    'Telegram off: Settings "Telegram" row opens the sign-in screen',
    (tester) async {
      _phone(tester);
      SharedPreferences.setMockInitialValues({telegramEnabledKey: false});
      final prefs = await tester.runAsync(
        SharedPreferences.getInstance,
      ) as SharedPreferences;
      final repo = await tester.runAsync(
        () => LibraryRepository.open(path: inMemoryDatabasePath),
      ) as LibraryRepository;
      addTearDown(repo.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ..._empty(),
            sharedPreferencesProvider.overrideWithValue(prefs),
            repositoryProvider.overrideWithValue(repo),
            telegramEnabledProvider.overrideWith(TelegramOff.new),
            tdClientProvider.overrideWithValue(TdClient.create()),
            authStateProvider.overrideWith(
              (ref) => Stream.value(const AuthWaitPhone()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Telegram'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Telegram'));
      await _settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(LoginScreen), findsOneWidget);
      // The switch stays off until sign-in completes.
      expect(prefs.getBool(telegramEnabledKey), isFalse);
    },
  );

  testWidgets('Turn off Telegram hides its songs and stops the Telegram work', (
    tester,
  ) async {
    _phone(tester);
    SharedPreferences.setMockInitialValues({telegramEnabledKey: true});
    final prefs = await tester.runAsync(
      SharedPreferences.getInstance,
    ) as SharedPreferences;
    final repo = await tester.runAsync(
      () => LibraryRepository.open(path: inMemoryDatabasePath),
    ) as LibraryRepository;
    addTearDown(repo.close);
    final control = _RecordingControl();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._empty(),
          sharedPreferencesProvider.overrideWithValue(prefs),
          repositoryProvider.overrideWithValue(repo),
          telegramEnabledProvider.overrideWith(TelegramOn.new),
          telegramConnectionProvider.overrideWith(TelegramConnected.new),
          telegramControlProvider.overrideWithValue(control),
        ],
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Turn off Telegram'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Turn off Telegram'));
    await _settle(tester);
    await tester.tap(find.text('Turn off'));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(prefs.getBool(telegramEnabledKey), isFalse);
    expect(control.calls, ['stop']);
    expect(find.text('Turn off Telegram'), findsNothing);
  });
}
