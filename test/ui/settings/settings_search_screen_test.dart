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
import 'package:tg_music/state/device_music_providers.dart';
import 'package:tg_music/state/effects_providers.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/storage/cache_manager.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/player/audio_effects.dart';
import 'package:tg_music/ui/screens/equalizer_screen.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../../support/fake_yt_api.dart';
import '../../support/telegram_fixtures.dart';

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}

/// Stands in for the audio pipeline: the equalizer page only reads its settings.
class _NoEffects extends Fake implements AudioEffects {
  @override
  EqSettings get settings => EqSettings.defaults;

  @override
  Stream<EqBandsStatus> get bandsChanges => const Stream.empty();

  @override
  EqBandsStatus get bandsStatus =>
      const EqBandsStatus(EqBandsPhase.unavailable);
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

/// Providers the Settings screen reads, all quiet: an empty library, no sync.
List<Override> _quiet(SharedPreferences prefs) => [
  sharedPreferencesProvider.overrideWithValue(prefs),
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
  coversMissingProvider.overrideWith((ref) async => 0),
  deviceSongCountProvider.overrideWith((ref) async => 0),
  cacheStatsProvider.overrideWith((ref) async => const CacheStats(0, 0, {})),
  audioEffectsProvider.overrideWithValue(_NoEffects()),
  eqBandsProvider.overrideWith((ref) async => null),
  thumbProvider.overrideWith((ref, id) async => null),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  required bool telegramOn,
}) async {
  _phone(tester);
  SharedPreferences.setMockInitialValues({
    youtubeEnabledKey: true,
    telegramEnabledKey: telegramOn,
  });
  final prefs =
      await tester.runAsync(SharedPreferences.getInstance) as SharedPreferences;
  final repo = await tester.runAsync(
    () => LibraryRepository.open(path: inMemoryDatabasePath),
  ) as LibraryRepository;
  addTearDown(repo.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ..._quiet(prefs),
        repositoryProvider.overrideWithValue(repo),
        telegramEnabledProvider.overrideWith(
          telegramOn ? TelegramOn.new : TelegramOff.new,
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: const SettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('typing lists matching rows and hides the groups', (
    tester,
  ) async {
    await _pumpSettings(tester, telegramOn: false);
    expect(find.text('Sources'), findsOneWidget);

    await _search(tester, 'stereo');

    expect(tester.takeException(), isNull);
    expect(find.text('Stereo swipe effect'), findsOneWidget);
    expect(find.text('Sources'), findsNothing);
    expect(find.text('Preview songs while swiping'), findsNothing);
  });

  testWidgets('a query that matches nothing says so', (tester) async {
    await _pumpSettings(tester, telegramOn: false);

    await _search(tester, 'zzqqxx');

    expect(find.text('No settings match "zzqqxx"'), findsOneWidget);
  });

  testWidgets('a sub-page result opens that sub-page', (tester) async {
    await _pumpSettings(tester, telegramOn: false);

    await _search(tester, 'loudness');
    await tester.tap(find.text('Loudness boost'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(EqualizerScreen), findsOneWidget);
  });

  testWidgets('Telegram rows are not offered while Telegram is off', (
    tester,
  ) async {
    await _pumpSettings(tester, telegramOn: false);

    await _search(tester, 'pick chats');

    expect(find.text('Pick chats'), findsNothing);
    expect(find.text('No settings match "pick chats"'), findsOneWidget);
  });

  testWidgets('clearing the search brings the groups back', (tester) async {
    await _pumpSettings(tester, telegramOn: false);
    await _search(tester, 'stereo');
    expect(find.text('Sources'), findsNothing);

    await _search(tester, '');

    expect(find.text('Sources'), findsOneWidget);
  });

  testWidgets('a row result clears the search and reveals the row', (
    tester,
  ) async {
    await _pumpSettings(tester, telegramOn: false);
    await _search(tester, 'fix song info');

    await tester.tap(find.text('Fix song info automatically'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // The groups are back (the list was scrolled down to the row).
    expect(find.textContaining('No settings match'), findsNothing);
    expect(find.text('Fix song info automatically'), findsOneWidget);
  });
}
