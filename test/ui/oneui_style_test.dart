import 'dart:math' as math;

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
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';
import 'package:tg_music/ui/screens/songs_tab.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/apple_style.dart';
import 'package:tg_music/ui/theme/oneui_style.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';
import 'package:tg_music/ui/widgets/oneui_shell.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

import 'gesture_test_support.dart';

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

List<Override> _fakeLibrary(List<Track> songs, {bool player = false}) => [
  telegramEnabledProvider.overrideWith(TelegramOn.new),
  telegramConnectionProvider.overrideWith(TelegramConnected.new),
  if (player)
    ...playerOverrides(FakePlayer())
  else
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

Future<ProviderContainer> _container({
  Map<String, Object> prefs = const {},
  List<Track> songs = const [],
  bool player = false,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(p),
      ..._fakeLibrary(songs, player: player),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Widget _host(ProviderContainer container, Widget home, ThemeData theme) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: theme, home: home),
    );

double _lum(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

/// WCAG contrast ratio of [fg] on [bg] (both opaque).
double _contrast(Color fg, Color bg) {
  final a = _lum(fg), b = _lum(bg);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

/// A BuildContext under [theme], for reading the context extensions.
Future<BuildContext> _contextUnder(WidgetTester tester, ThemeData theme) async {
  late BuildContext captured;
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: theme,
      home: Builder(
        builder: (c) {
          captured = c;
          return const SizedBox();
        },
      ),
    ),
  );
  return captured;
}

void main() {
  group('preference', () {
    test('oneUi round-trips through the stored pref', () async {
      final container = await _container();
      expect(container.read(appStyleProvider), AppStyle.apple);

      await container.read(appStyleProvider.notifier).set(AppStyle.oneUi);
      expect(container.read(appStyleProvider), AppStyle.oneUi);

      final prefs = container.read(sharedPreferencesProvider);
      expect(prefs.getString(appStylePrefKey), 'oneUi');

      // A fresh container reads it back from the stored value.
      final again = await _container(prefs: {appStylePrefKey: 'oneUi'});
      expect(again.read(appStyleProvider), AppStyle.oneUi);
    });

    test('unknown stored values still fall back to apple', () async {
      final container = await _container(prefs: {appStylePrefKey: 'samsung'});
      expect(container.read(appStyleProvider), AppStyle.apple);
    });
  });

  group('theme', () {
    test('buildOneUi carries OneUiTokens and is not Apple', () {
      for (final b in Brightness.values) {
        final theme = AppTheme.buildOneUi(b);
        final tokens = theme.extension<OneUiTokens>();
        expect(tokens, isNotNull, reason: b.name);
        expect(tokens!.brightness, b);
        expect(theme.extension<AppleTokens>(), isNull, reason: b.name);
        expect(theme.brightness, b);
      }
    });

    testWidgets('isApple stays false and isOneUi is true', (tester) async {
      final light = await _contextUnder(
        tester,
        AppTheme.buildOneUi(Brightness.light),
      );
      expect(light.isOneUi, isTrue);
      expect(light.isApple, isFalse);
      expect(light.oneUi, isNotNull);

      final material = await _contextUnder(
        tester,
        AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      );
      expect(material.isOneUi, isFalse);
      expect(material.oneUi, isNull);
    });

    testWidgets('layoutTokens gives the One UI palette in each brightness', (
      tester,
    ) async {
      final light = await _contextUnder(
        tester,
        AppTheme.buildOneUi(Brightness.light),
      );
      expect(light.layoutTokens.accent, const Color(0xFF0063D3));
      expect(light.layoutTokens.background, const Color(0xFFF6F6F6));
      expect(light.layoutTokens.groupedCell, const Color(0xFFFFFFFF));
      expect(light.layoutTokens.isDark, isFalse);

      final dark = await _contextUnder(
        tester,
        AppTheme.buildOneUi(Brightness.dark),
      );
      expect(dark.layoutTokens.accent, const Color(0xFF4A9AFF));
      expect(dark.layoutTokens.background, Colors.black);
      expect(dark.layoutTokens.groupedCell, const Color(0xFF171717));
      expect(dark.layoutTokens.isDark, isTrue);
    });

    test('the layout tokens are an AppleTokens built from the palette', () {
      const t = OneUiTokens.light;
      final layout = t.layout;
      expect(layout.accent, t.accent);
      expect(layout.label, t.label);
      expect(layout.secondaryLabel, t.secondaryLabel);
      expect(layout.separator, t.separator);
      expect(layout.fill, t.fill);
      expect(layout.elevated, t.elevated);
      expect(layout.barMaterial, t.background);
    });

    test('shape and header constants match the spec', () {
      expect(OneUiTokens.cardRadius, 26);
      expect(OneUiTokens.gridArtRadius, 22);
      expect(OneUiTokens.rowArtRadius, 12);
      expect(OneUiTokens.sheetRadius, 28);
      expect(OneUiTokens.headerFraction, 0.35);
    });

    test('copyWith and lerp keep the tokens usable', () {
      const light = OneUiTokens.light;
      final swapped = light.copyWith(accent: const Color(0xFFFF0000));
      expect(swapped.accent, const Color(0xFFFF0000));
      expect(swapped.label, light.label);
      expect(light.lerp(OneUiTokens.dark, 0).accent, light.accent);
      expect(light.lerp(OneUiTokens.dark, 0).label, light.label);
      final mid = light.lerp(OneUiTokens.dark, 0.5);
      expect(mid.accent, isNot(light.accent));
      expect(mid.accent, isNot(OneUiTokens.dark.accent));
      final end = light.lerp(OneUiTokens.dark, 1);
      expect(end.brightness, Brightness.dark);
      expect(end.background, OneUiTokens.dark.background);
      expect(light.lerp(null, 0.5).accent, light.accent);
    });

    test('Material and Apple themes still have no One UI tokens', () {
      expect(
        AppTheme.buildApple(Brightness.light).extension<OneUiTokens>(),
        isNull,
      );
      expect(
        AppTheme.build(AppTheme.fallbackScheme(Brightness.dark))
            .extension<OneUiTokens>(),
        isNull,
      );
    });
  });

  group('One UI palette meets WCAG AA', () {
    // Body text and icons on every surface a One UI screen draws on.
    final surfaces = [
      (name: 'background', pick: (OneUiTokens t) => t.background),
      (name: 'card', pick: (OneUiTokens t) => t.card),
      (name: 'elevated', pick: (OneUiTokens t) => t.elevated),
    ];
    for (final t in [OneUiTokens.light, OneUiTokens.dark]) {
      final name = t.isDark ? 'dark' : 'light';

      test('$name: label and secondary label on every surface are 4.5:1', () {
        for (final s in [
          ...surfaces,
          (name: 'fill', pick: (OneUiTokens t) => t.fill),
        ]) {
          final bg = s.pick(t);
          expect(
            _contrast(t.label, bg),
            greaterThanOrEqualTo(4.5),
            reason: 'label on ${s.name}',
          );
          expect(
            _contrast(t.secondaryLabel, bg),
            greaterThanOrEqualTo(4.5),
            reason: 'secondaryLabel on ${s.name}',
          );
        }
      });

      test('$name: accent text and error text are 4.5:1 on every surface', () {
        for (final s in surfaces) {
          final bg = s.pick(t);
          expect(
            _contrast(t.accent, bg),
            greaterThanOrEqualTo(4.5),
            reason: 'accent text on ${s.name}',
          );
          expect(
            _contrast(t.error, bg),
            greaterThanOrEqualTo(4.5),
            reason: 'error text on ${s.name}',
          );
        }
      });

      test('$name: white on accentFill is 4.5:1 (filled buttons, chips)', () {
        expect(_contrast(t.onAccent, t.accentFill), greaterThanOrEqualTo(4.5));
      });

      test(
        '$name: glyphs (accent, accentFill, error) are 3:1 on every surface',
        () {
          for (final s in surfaces) {
            final bg = s.pick(t);
            expect(
              _contrast(t.accent, bg),
              greaterThanOrEqualTo(3.0),
              reason: 'accent glyph on ${s.name}',
            );
            expect(
              _contrast(t.accentFill, bg),
              greaterThanOrEqualTo(3.0),
              reason: 'accentFill glyph on ${s.name}',
            );
            expect(
              _contrast(t.error, bg),
              greaterThanOrEqualTo(3.0),
              reason: 'error glyph on ${s.name}',
            );
          }
        },
      );

      test(
        '$name: tertiary label is hint-only, at least 3:1 on every surface',
        () {
          // Hints and disabled text only (the spec's non-essential tier), so it
          // is held to the 3:1 large-text / glyph bar rather than 4.5:1.
          for (final s in surfaces) {
            expect(
              _contrast(t.tertiaryLabel, s.pick(t)),
              greaterThanOrEqualTo(3.0),
              reason: 'tertiaryLabel on ${s.name}',
            );
          }
        },
      );
    }

    test(
      'light accentFill is the accent; dark accentFill is the darker blue',
      () {
        expect(OneUiTokens.light.accentFill, OneUiTokens.light.accent);
        expect(OneUiTokens.dark.accentFill, const Color(0xFF1F6FE5));
        expect(OneUiTokens.dark.accent, const Color(0xFF4A9AFF));
      },
    );
  });

  group('One UI shell', () {
    Finder headerTitle(String text) => find.descendant(
      of: find.byType(OneUiTitleBar),
      matching: find.text(text),
    );

    testWidgets('the tall header is large at the top and collapses on scroll', (
      tester,
    ) async {
      _phone(tester);
      final songs = [for (var i = 0; i < 40; i++) _song('1_$i', 'Song $i')];
      final container = await _container(songs: songs);
      await tester.pumpWidget(
        _host(
          container,
          const HomeScreen(),
          AppTheme.buildOneUi(Brightness.light),
        ),
      );
      await tester.pumpAndSettle();

      final bar = find.descendant(
        of: find.byKey(const ValueKey('oneui-tab-bar')),
        matching: find.text('Songs'),
      );
      await tester.tap(bar);
      await tester.pumpAndSettle();

      // At rest: 35% of the 800 px screen, title at 32.
      expect(
        tester.getSize(find.byType(OneUiTitleBar)).height,
        closeTo(280, 1),
      );
      expect(
        tester.widget<Text>(headerTitle('Songs')).style!.fontSize,
        closeTo(32, 0.01),
      );

      // Scrolled: the header is the 56 px bar with the title at 20.
      await tester.drag(
        find
            .descendant(
              of: find.byType(SongsTab),
              matching: find.byType(TrackTile),
            )
            .first,
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(OneUiTitleBar)).height, closeTo(56, 1));
      expect(
        tester.widget<Text>(headerTitle('Songs')).style!.fontSize,
        closeTo(20, 0.01),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the One UI bottom bar is full width and renders all tabs', (
      tester,
    ) async {
      _phone(tester);
      final container = await _container();
      await tester.pumpWidget(
        _host(
          container,
          const HomeScreen(),
          AppTheme.buildOneUi(Brightness.dark),
        ),
      );
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey('oneui-tab-bar'));
      expect(bar, findsOneWidget);
      expect(tester.getSize(bar).width, 360);
      for (final label in const [
        'Home',
        'Songs',
        'Artists',
        'Albums',
        'Playlists',
      ]) {
        expect(
          find.descendant(of: bar, matching: find.text(label)),
          findsOneWidget,
          reason: label,
        );
      }
    });

    testWidgets(
      'the One UI mini player is a rounded card with a thin accent line',
      (tester) async {
        _phone(tester);
        final container = await _container(
          songs: [_song('1_1', 'First Song')],
          player: true,
        );
        await tester.pumpWidget(
          _host(
            container,
            const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: MiniPlayer(),
              ),
            ),
            AppTheme.buildOneUi(Brightness.light),
          ),
        );
        await tester.pumpAndSettle();

        final mini = find.byType(MiniPlayer);
        expect(mini, findsOneWidget);
        final card = find.descendant(
          of: mini,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Material &&
                w.shape is RoundedRectangleBorder &&
                (w.shape! as RoundedRectangleBorder).borderRadius ==
                    BorderRadius.circular(OneUiTokens.cardRadius),
          ),
        );
        expect(card, findsOneWidget);
        expect(tester.widget<Material>(card).color, OneUiTokens.light.card);

        final line = find.descendant(
          of: mini,
          matching: find.byType(LinearProgressIndicator),
        );
        expect(line, findsOneWidget);
        expect(tester.getSize(line).height, 2);
        expect(
          tester.widget<LinearProgressIndicator>(line).color,
          OneUiTokens.light.accent,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets(
    'App uses the One UI theme in both modes, without dynamic colour',
    (tester) async {
      final container = await _container(prefs: {appStylePrefKey: 'oneUi'});
      final scoped = ProviderContainer(
        parent: container,
        overrides: [
          telegramEnabledProvider.overrideWith(TelegramOn.new),
          telegramConnectionProvider.overrideWith(TelegramConnected.new),
          authStateProvider.overrideWith((ref) => const Stream.empty()),
        ],
      );
      addTearDown(scoped.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: scoped, child: const App()),
      );
      await tester.pump();

      ThemeData theme() =>
          Theme.of(tester.element(find.byType(Scaffold).first));
      expect(container.read(appStyleProvider), AppStyle.oneUi);
      expect(theme().extension<OneUiTokens>(), isNotNull);
      expect(theme().extension<AppleTokens>(), isNull);
      expect(theme().brightness, Brightness.light);

      await container.read(themeModeProvider.notifier).set(ThemeMode.dark);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(theme().brightness, Brightness.dark);
      expect(theme().extension<OneUiTokens>()!.isDark, isTrue);
      expect(theme().scaffoldBackgroundColor, Colors.black);
    },
  );

  testWidgets('Settings lists One UI as a Style choice and writes it', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container();
    await tester.pumpWidget(
      _host(
        container,
        const SettingsScreen(),
        AppTheme.buildOneUi(Brightness.light),
      ),
    );
    await tester.pumpAndSettle();

    await revealSetting(tester, find.text('Style'));
    expect(find.text('Style'), findsOneWidget);
    expect(find.text('One UI'), findsOneWidget);
    await tester.tap(find.text('One UI'));
    await tester.pumpAndSettle();
    expect(container.read(appStyleProvider), AppStyle.oneUi);
    expect(
      container.read(sharedPreferencesProvider).getString(appStylePrefKey),
      'oneUi',
    );
  });

  for (final brightness in Brightness.values) {
    final name = brightness.name;

    testWidgets('One UI $name: Home, Settings and Now Playing build', (
      tester,
    ) async {
      _phone(tester);
      final theme = AppTheme.buildOneUi(brightness);
      final container = await _container(
        songs: [_song('1_1', 'First Song')],
        player: true,
      );

      await tester.pumpWidget(_host(container, const HomeScreen(), theme));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(MiniPlayer), findsOneWidget);

      await tester.pumpWidget(_host(container, const SettingsScreen(), theme));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await revealSetting(tester, find.text('One UI'));
      expect(find.text('One UI'), findsOneWidget);

      await tester.pumpWidget(_host(container, const HomeScreen(), theme));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Fake Song'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });
  }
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
