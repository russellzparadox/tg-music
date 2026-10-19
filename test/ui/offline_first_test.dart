import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../support/yt_fakes.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/background.dart';
import 'package:tg_music/state/device_music_providers.dart';
import 'package:tg_music/state/lyrics_providers.dart';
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
import 'package:tg_music/state/yt_account_providers.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/ui/app.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';

import '../support/fake_yt_api.dart';
import '../support/telegram_fixtures.dart';

Track _song(String id, String title) => Track(
  id: id,
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-$id',
  title: title,
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime(2024),
);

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

/// Every network-backed provider the library pages read, failing as they do
/// with no network.
class _Offline extends Fake implements YtMusicApi {
  @override
  Future<YtHomeFeed> browseHome() async => throw StateError('no network');
}

/// The library as the local database answers it (no network involved).
List<Override> _localLibrary(List<Track> songs) => [
  playerServiceProvider.overrideWithValue(_FakePlayer()),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  playerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
  libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
  libraryTracksProvider.overrideWith((ref, LibraryQuery q) async => songs),
  groupListProvider.overrideWith(
    (ref, GroupField f) async => const <LibraryGroup>[],
  ),
  activeSyncProvider.overrideWithValue(null),
  activeDownloadProvider.overrideWithValue(null),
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
  recentlyAddedProvider.overrideWith((ref) async => songs),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('a remembered session opens Home while TDLib never answers', (
    tester,
  ) async {
    _phone(tester);
    SharedPreferences.setMockInitialValues({
      telegramEnabledKey: true,
      telegramSessionKey: true,
    });
    final prefs = await tester.runAsync(
      SharedPreferences.getInstance,
    ) as SharedPreferences;
    final repo = await tester.runAsync(
      () => LibraryRepository.open(path: inMemoryDatabasePath),
    ) as LibraryRepository;
    addTearDown(repo.close);
    // TDLib is created but never asked for anything: the sign-in never
    // answers, so the app must not wait for it.
    final td = TdClient.create();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._localLibrary([_song('1_1', 'Remembered Song')]),
          sharedPreferencesProvider.overrideWithValue(prefs),
          repositoryProvider.overrideWithValue(repo),
          tdClientProvider.overrideWithValue(td),
          authStateProvider.overrideWith((ref) => const Stream.empty()),
          sourceChatsProvider.overrideWith(
            (ref) async => const [SourceChat(chatId: 1, title: 'Music')],
          ),
          telegramBackgroundProvider.overrideWith((ref) {}),
          sessionStartProvider.overrideWith((ref) {}),
          coverAutoLoaderProvider.overrideWith((ref) {}),
          backgroundServicesProvider.overrideWith((ref) {}),
          // Real database reads are slow under fake time; the count is not
          // part of this test.
          deviceSongCountProvider.overrideWith((ref) async => 0),
          lyricsPrefetchProvider.overrideWith((ref) {}),
          ytApiProvider.overrideWithValue(FakeYtMusicApi()),
          ...ytTestOverrides(),
          thumbProvider.overrideWith((ref, id) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: const RootGate(),
        ),
      ),
    );

    // Within a short frame budget (about one second of frames), Home is up.
    var frames = 0;
    while (!tester.any(find.byType(HomeScreen)) && frames < 60) {
      await tester.pump(const Duration(milliseconds: 16));
      frames++;
    }
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(frames, lessThan(60));
    // The sections fill in from the local database.
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Remembered Song'), findsWidgets);
    expect(td.isStarted, isFalse, reason: 'no TDLib call on the way to Home');
    expect(tester.takeException(), isNull);
    // Let the database reads the pages started finish, then drop the tree.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every library page renders when the network providers throw', (
    tester,
  ) async {
    _phone(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await tester.runAsync(
      SharedPreferences.getInstance,
    ) as SharedPreferences;
    final song = _song('1_1', 'Local Song');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._localLibrary([song]),
          telegramEnabledProvider.overrideWith(TelegramOn.new),
          telegramConnectionProvider.overrideWith(TelegramConnected.new),
          tdClientProvider.overrideWithValue(TdClient.create()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          chatsProvider.overrideWith(
            (ref) => Stream.error(StateError('offline')),
          ),
          syncProgressProvider.overrideWith(
            (ref) => Stream.error(StateError('offline')),
          ),
          ytApiProvider.overrideWithValue(_Offline()),
          ...ytTestOverrides(),
          ytHomeFeedProvider.overrideWith(
            (ref) => Stream.error(StateError('no network')),
          ),
          thumbProvider.overrideWith(
            (ref, id) async => throw StateError('no network'),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Recently added'), findsOneWidget);
    expect(find.text('Local Song'), findsWidgets);

    await tester.tap(find.text('Songs'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Local Song'), findsOneWidget);
  });
}
