import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/device/device_music_service.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/cover_loader_providers.dart';
import 'package:tg_music/state/device_music_providers.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/state/effects_providers.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/telegram/auth_service.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/ui/app.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/screens/login_screen.dart';
import 'package:tg_music/ui/screens/welcome_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../support/fake_yt_api.dart';

/// Every read of a Telegram provider, recorded even when the reader swallows
/// the error. Local mode must leave it empty.
final _telegramReads = <String>[];

Never _forbidden(String what) {
  _telegramReads.add(what);
  throw StateError('Telegram provider read in local mode: $what');
}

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

class _FakeDevice implements DeviceMusicPlatform {
  @override
  Future<List<DeviceSong>> scan() async => const [];
}

/// Permission grants for the device music scan (permission_handler's channel).
void _grantPermissions() => _setPermissionStatus(1);

/// Denies the device music permission (permission_handler status 0).
void _denyPermissions() => _setPermissionStatus(0);

void _setPermissionStatus(int status) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async {
          if (call.method == 'requestPermissions') {
            return {for (final p in call.arguments as List) p as int: status};
          }
          if (call.method == 'checkPermissionStatus') return status;
          return null;
        },
      );
}

/// The app with nothing chosen yet, and every Telegram entry point made to
/// fail if it is read.
List<Override> _overrides(
  SharedPreferences prefs,
  LibraryRepository repo, {
  bool allowTelegramClient = false,
}) => [
  sharedPreferencesProvider.overrideWithValue(prefs),
  repositoryProvider.overrideWithValue(repo),
  deviceMusicPlatformProvider.overrideWithValue(_FakeDevice()),
  playerServiceProvider.overrideWithValue(_FakePlayer()),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  playerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
  if (!allowTelegramClient)
    tdClientProvider.overrideWith((ref) => _forbidden('tdClientProvider')),
  if (!allowTelegramClient)
    authServiceProvider.overrideWith(
      (ref) => _forbidden('authServiceProvider'),
    ),
  if (!allowTelegramClient)
    authStateProvider.overrideWith((ref) => _forbidden('authStateProvider')),
  ytApiProvider.overrideWithValue(FakeYtMusicApi()),
  downloadsByFileProvider.overrideWith(_NoDownloads.new),
  activeSyncProvider.overrideWithValue(null),
  activeDownloadProvider.overrideWithValue(null),
  eqSettingsProvider.overrideWith((ref) => const Stream.empty()),
  fadeLengthProvider.overrideWith((ref) => const Stream.empty()),
  downloadAheadProvider.overrideWith((ref) => const Stream.empty()),
  coverLoadProgressProvider.overrideWith(
    (ref) => Stream.value(const CoverLoadProgress()),
  ),
  thumbProvider.overrideWith((ref, id) async => null),
];

Future<void> _pumpRoot(
  WidgetTester tester, {
  required Map<String, Object> prefs,
  bool allowTelegramClient = false,
  List<Override> extra = const [],
  ThemeData? theme,
}) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  final p =
      await tester.runAsync(SharedPreferences.getInstance) as SharedPreferences;
  // Real async I/O (sqflite): it cannot finish inside the fake clock.
  final repo = await tester.runAsync(
    () => LibraryRepository.open(path: inMemoryDatabasePath),
  ) as LibraryRepository;
  addTearDown(repo.close);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ..._overrides(p, repo, allowTelegramClient: allowTelegramClient),
        ...extra,
      ],
      child: MaterialApp(
        theme:
            theme ?? AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: const RootGate(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Lets real async work (sqflite, permission channel) finish, then settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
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

  testWidgets('first launch shows Welcome with the three choices', (
    tester,
  ) async {
    await _pumpRoot(tester, prefs: {});

    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.text('TG Music'), findsOneWidget);
    expect(find.text('Use music on this phone'), findsOneWidget);
    expect(find.text('Connect Telegram'), findsOneWidget);
    final youtube = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('welcome-youtube')),
    );
    expect(youtube.value, isTrue, reason: 'YouTube Music defaults to on');
  });

  testWidgets(
    '"Use music on this phone" lands in the library and reads no TDLib or auth provider',
    (tester) async {
      _grantPermissions();
      _telegramReads.clear();
      await _pumpRoot(tester, prefs: {});

      await tester.tap(find.text('Use music on this phone'));
      await _settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(telegramEnabledKey), isFalse);
      expect(prefs.getBool(DeviceMusicPrefs.enabledKey), isTrue);
      expect(prefs.getBool(youtubeEnabledKey), isTrue);
      expect(_telegramReads, isEmpty);
    },
  );

  testWidgets(
    'a refused permission keeps Welcome open with an "Allow access" button',
    (tester) async {
      _denyPermissions();
      _telegramReads.clear();
      await _pumpRoot(tester, prefs: {});

      await tester.tap(find.text('Use music on this phone'));
      await _settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
      expect(
        find.text('Allow access to music on this phone to find your songs.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('welcome-allow-access')),
        findsOneWidget,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(telegramEnabledKey), isNull);
      expect(_telegramReads, isEmpty);
    },
  );

  testWidgets('the tapped choice shows a progress spinner while it runs', (
    tester,
  ) async {
    _grantPermissions();
    await _pumpRoot(tester, prefs: {});

    await tester.tap(find.text('Use music on this phone'));
    await tester.pump();

    final device = find.byKey(const ValueKey('welcome-use-device'));
    expect(
      find.descendant(
        of: device,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('welcome-connect-telegram')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    await _settle(tester);
  });

  testWidgets(
    '"Connect Telegram" switches Telegram on and runs the login flow',
    (tester) async {
      await _pumpRoot(
        tester,
        prefs: {},
        allowTelegramClient: true,
        extra: [
          tdClientProvider.overrideWithValue(TdClient.create()),
          authStateProvider.overrideWith(
            (ref) => Stream.value(const AuthWaitPhone()),
          ),
        ],
      );

      await tester.tap(find.text('Connect Telegram'));
      await _settle(tester);

      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(telegramEnabledKey), isTrue);
    },
  );

  testWidgets('the Welcome screen renders in Apple, Material and One UI', (
    tester,
  ) async {
    for (final theme in [
      AppTheme.buildApple(Brightness.light),
      AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      AppTheme.buildOneUi(Brightness.light),
    ]) {
      await _pumpRoot(tester, prefs: {}, theme: theme);
      expect(tester.takeException(), isNull);
      expect(find.text('Use music on this phone'), findsOneWidget);
      expect(find.text('Connect Telegram'), findsOneWidget);
      expect(find.text('YouTube Music'), findsOneWidget);
    }
  });
}
