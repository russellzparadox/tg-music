import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

import '../support/telegram_fixtures.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/ui/app.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/apple_style.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

import 'package:tg_music/state/youtube_providers.dart';

import '../support/fake_yt_api.dart';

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

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}

List<Override> _fakeLibrary(List<Track> songs) => [
  telegramEnabledProvider.overrideWith(TelegramOn.new),
  telegramConnectionProvider.overrideWith(TelegramConnected.new),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
  sourceChatsProvider.overrideWith((ref) async => const <SourceChat>[]),
  libraryTracksProvider.overrideWith((ref, LibraryQuery q) async => songs),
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
  thumbProvider.overrideWith((ref, id) async => null),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Widget _host(ProviderContainer container, Widget home, {ThemeData? theme}) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme ?? AppTheme.buildApple(Brightness.light),
        home: home,
      ),
    );

Future<ProviderContainer> _container({
  Map<String, Object> prefs = const {},
  List<Track> songs = const [],
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(p),
      ..._fakeLibrary(songs),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test(
    'buildApple carries tokens, Apple colours and Cupertino transitions',
    () {
      final light = AppTheme.buildApple(Brightness.light);
      final dark = AppTheme.buildApple(Brightness.dark);
      expect(light.extension<AppleTokens>()!.accent, const Color(0xFFD0132D));
      expect(dark.extension<AppleTokens>()!.accent, const Color(0xFFFC3C44));
      expect(light.colorScheme.primary, const Color(0xFFD0132D));
      expect(light.colorScheme.surface, Colors.white);
      expect(dark.colorScheme.surface, Colors.black);
      expect(dark.scaffoldBackgroundColor, Colors.black);
      expect(light.textTheme.headlineLarge!.fontSize, 34);
      expect(light.textTheme.bodyLarge!.fontSize, 17);
      expect(
        light.pageTransitionsTheme.builders[TargetPlatform.android],
        isA<CupertinoPageTransitionsBuilder>(),
      );
      // The Material theme has no tokens.
      expect(
        AppTheme.build(AppTheme.fallbackScheme(Brightness.light))
            .extension<AppleTokens>(),
        isNull,
      );
    },
  );

  testWidgets('App builds in both styles and follows the theme mode', (
    tester,
  ) async {
    final container = await _container();
    final overrides = [
      telegramEnabledProvider.overrideWith(TelegramOn.new),
      telegramConnectionProvider.overrideWith(TelegramConnected.new),
      authStateProvider.overrideWith((ref) => const Stream.empty()),
    ];
    final scoped = ProviderContainer(parent: container, overrides: overrides);
    addTearDown(scoped.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: scoped, child: const App()),
    );
    await tester.pump();

    ThemeData theme() => Theme.of(tester.element(find.byType(Scaffold).first));
    // Apple is the default.
    expect(container.read(appStyleProvider), AppStyle.apple);
    expect(theme().extension<AppleTokens>(), isNotNull);

    await container.read(appStyleProvider.notifier).set(AppStyle.material);
    // The theme change animates.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(theme().extension<AppleTokens>(), isNull);

    await container.read(appStyleProvider.notifier).set(AppStyle.apple);
    await container.read(themeModeProvider.notifier).set(ThemeMode.dark);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(theme().brightness, Brightness.dark);
    expect(theme().extension<AppleTokens>()!.isDark, isTrue);
  });

  testWidgets('Settings Style and Theme controls write the providers', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container();
    await tester.pumpWidget(_host(container, const SettingsScreen()));
    await tester.pumpAndSettle();

    await revealSetting(tester, find.text('Style'));
    expect(find.text('Style'), findsOneWidget);
    expect(find.text('Apple Music'), findsOneWidget);
    expect(find.text('Theme'), findsOneWidget);

    await revealSetting(tester, find.text('Material'));
    await tester.tap(find.text('Material'));
    await tester.pumpAndSettle();
    expect(container.read(appStyleProvider), AppStyle.material);

    await revealSetting(tester, find.text('Dark'));
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.dark);

    await revealSetting(tester, find.text('Apple Music'));
    await tester.tap(find.text('Apple Music'));
    await tester.pumpAndSettle();
    expect(container.read(appStyleProvider), AppStyle.apple);
  });

  testWidgets('Settings controls also work in the Material style', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container();
    await tester.pumpWidget(
      _host(
        container,
        const SettingsScreen(),
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      ),
    );
    await tester.pumpAndSettle();
    await revealSetting(tester, find.byType(SegmentedButton<AppStyle>));
    expect(find.byType(SegmentedButton<AppStyle>), findsOneWidget);
    await revealSetting(tester, find.text('Pure black theme'));
    expect(find.text('Pure black theme'), findsOneWidget);

    await revealSetting(tester, find.text('Light'));
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.light);
  });

  testWidgets('Apple Home shell shows the floating tab bar and switches tabs', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(songs: [_song('1_1', 'First Song')]);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Home'), findsWidgets);
    await tester.tap(find.text('Songs'));
    await tester.pumpAndSettle();
    expect(find.text('First Song'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Shuffle'), findsOneWidget);
    expect(find.byType(TrackTile), findsOneWidget);
  });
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
