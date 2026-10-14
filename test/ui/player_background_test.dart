import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/cover_palette.dart';
import 'package:tg_music/ui/widgets/appearance_dialogs.dart';
import 'package:tg_music/ui/widgets/player_background.dart';

Track _track({String? coverPath}) => Track(
  id: '1_2',
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-1_2',
  title: 'Song',
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'song.mp3',
  dateAdded: DateTime(2024),
  coverPath: coverPath,
);

/// First color of every gradient painted in the tree.
List<Color> _gradientStarts(WidgetTester tester) => [
  for (final box in tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)))
    if (box.decoration case BoxDecoration(gradient: final LinearGradient g))
      g.colors.first,
];

Future<SharedPreferences> _prefs(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

Future<void> _pump(
  WidgetTester tester, {
  required SharedPreferences prefs,
  required Track track,
  List<dynamic> extra = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs), ...extra],
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: PlayerBackground(
          track: track,
          child: const Scaffold(
            backgroundColor: Colors.transparent,
            body: Text('controls'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  final light = AppTheme.fallbackScheme(Brightness.light);
  final standardStart = light.primaryContainer.withValues(alpha: 0.55);

  group('appearance providers', () {
    test('default to standard background and no pure black', () async {
      final prefs = await _prefs({});
      final c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      expect(c.read(playerBackgroundProvider), PlayerBackgroundStyle.standard);
      expect(c.read(blackThemeProvider), isFalse);
    });

    test('persist across restarts', () async {
      final prefs = await _prefs({});
      final c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      await c
          .read(playerBackgroundProvider.notifier)
          .set(PlayerBackgroundStyle.blur);
      await c.read(blackThemeProvider.notifier).set(true);
      c.dispose();
      expect(prefs.getString(playerBackgroundPrefKey), 'blur');
      final again = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(again.dispose);
      expect(again.read(playerBackgroundProvider), PlayerBackgroundStyle.blur);
      expect(again.read(blackThemeProvider), isTrue);
    });

    test('unknown stored style falls back to standard', () async {
      final prefs = await _prefs({playerBackgroundPrefKey: 'neon'});
      final c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      expect(c.read(playerBackgroundProvider), PlayerBackgroundStyle.standard);
    });

    test('work without preferences', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(playerBackgroundProvider), PlayerBackgroundStyle.standard);
      expect(c.read(blackThemeProvider), isFalse);
    });
  });

  group('contrastRatio', () {
    test('known values', () {
      expect(
        contrastRatio(const Color(0xFF000000), const Color(0xFFFFFFFF)),
        closeTo(21, 0.001),
      );
      expect(
        contrastRatio(const Color(0xFFFFFFFF), const Color(0xFF000000)),
        closeTo(21, 0.001),
      );
      expect(
        contrastRatio(const Color(0xFF777777), const Color(0xFF777777)),
        closeTo(1, 0.001),
      );
      // #767676 on white is the classic 4.54:1 grey.
      expect(
        contrastRatio(const Color(0xFF767676), const Color(0xFFFFFFFF)),
        closeTo(4.54, 0.01),
      );
    });
  });

  group('blur scrim contrast', () {
    const backdrops = <Color>[
      Color(0xFF000000),
      Color(0xFFFFFFFF),
      Color(0xFFFF0000),
      Color(0xFF0000FF),
    ];
    for (final brightness in Brightness.values) {
      test('$brightness keeps text legible over any cover pixel', () {
        final s = AppTheme.fallbackScheme(brightness);
        for (final worst in backdrops) {
          final bg = Color.alphaBlend(
            s.surface.withValues(alpha: kBlurScrimAlpha),
            worst,
          );
          expect(
            contrastRatio(s.onSurface, bg),
            greaterThanOrEqualTo(4.5),
            reason: 'onSurface over $worst',
          );
          expect(
            contrastRatio(s.onSurfaceVariant, bg),
            greaterThanOrEqualTo(3.0),
            reason: 'onSurfaceVariant over $worst',
          );
        }
      });
    }
  });

  group('PlayerBackground', () {
    testWidgets('standard paints the theme tint', (tester) async {
      final prefs = await _prefs({});
      await _pump(tester, prefs: prefs, track: _track());
      expect(_gradientStarts(tester), contains(standardStart));
      expect(find.text('controls'), findsOneWidget);
    });

    testWidgets('blur with a missing cover falls back to standard', (
      tester,
    ) async {
      final prefs = await _prefs({playerBackgroundPrefKey: 'blur'});
      await _pump(
        tester,
        prefs: prefs,
        track: _track(coverPath: '/does/not/exist/cover.jpg'),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.byType(ImageFiltered), findsNothing);
      expect(_gradientStarts(tester), contains(standardStart));

      await _pump(tester, prefs: prefs, track: _track());
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.byType(ImageFiltered), findsNothing);
    });

    testWidgets('blur with a cover draws the blurred, scrimmed image', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('player_bg');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cover = File('${dir.path}/cover.jpg')..writeAsBytesSync([0, 1, 2]);
      final prefs = await _prefs({playerBackgroundPrefKey: 'blur'});
      await _pump(
        tester,
        prefs: prefs,
        track: _track(coverPath: cover.path),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ImageFiltered), findsOneWidget);
      final scrim = light.surface.withValues(alpha: kBlurScrimAlpha);
      expect(
        tester
            .widgetList<ColoredBox>(find.byType(ColoredBox))
            .any((b) => b.color == scrim),
        isTrue,
      );
      expect(
        find.ancestor(
          of: find.byType(ImageFiltered),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
      // Undecodable bytes must not throw out of the widget.
      tester.takeException();
    });

    testWidgets('gradient shows standard while the palette is pending', (
      tester,
    ) async {
      final pending = Completer<ColorScheme?>();
      final prefs = await _prefs({playerBackgroundPrefKey: 'gradient'});
      await _pump(
        tester,
        prefs: prefs,
        track: _track(coverPath: '/covers/a.jpg'),
        extra: [coverSchemeProvider.overrideWith((ref, key) => pending.future)],
      );
      expect(_gradientStarts(tester), contains(standardStart));
    });

    testWidgets('gradient uses the cover colors once loaded', (tester) async {
      final cover = ColorScheme.fromSeed(seedColor: const Color(0xFF00AA44));
      final prefs = await _prefs({playerBackgroundPrefKey: 'gradient'});
      await _pump(
        tester,
        prefs: prefs,
        track: _track(coverPath: '/covers/a.jpg'),
        extra: [coverSchemeProvider.overrideWith((ref, key) async => cover)],
      );
      await tester.pumpAndSettle();
      expect(_gradientStarts(tester), [cover.primaryContainer]);
    });

    testWidgets('gradient with a null palette stays standard', (tester) async {
      final prefs = await _prefs({playerBackgroundPrefKey: 'gradient'});
      await _pump(
        tester,
        prefs: prefs,
        track: _track(coverPath: '/covers/a.jpg'),
        extra: [coverSchemeProvider.overrideWith((ref, key) async => null)],
      );
      await tester.pumpAndSettle();
      expect(_gradientStarts(tester), [standardStart]);
    });
  });

  testWidgets('background dialog saves the pick and closes', (tester) async {
    final prefs = await _prefs({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showPlayerBackgroundDialog(context, ref),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Player background'), findsOneWidget);
    expect(find.text('Colors from the album cover'), findsOneWidget);
    final row = tester.getSize(
      find.widgetWithText(RadioListTile<PlayerBackgroundStyle>, 'Blur'),
    );
    expect(row.height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('Blur'));
    await tester.pumpAndSettle();
    expect(find.text('Player background'), findsNothing);
    expect(prefs.getString(playerBackgroundPrefKey), 'blur');
  });
}
