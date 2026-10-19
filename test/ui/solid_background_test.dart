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

Future<SharedPreferences> _prefs(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

/// Pumps a [PlayerBackground] in [theme] over a probe child that records the
/// theme it sees.
Future<ThemeData> _pump(
  WidgetTester tester, {
  required SharedPreferences prefs,
  required Track track,
  ThemeData? theme,
  List<dynamic> extra = const [],
}) async {
  late ThemeData seen;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs), ...extra],
      child: MaterialApp(
        theme:
            theme ?? AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: PlayerBackground(
          track: track,
          child: Builder(
            builder: (context) {
              seen = Theme.of(context);
              return const Scaffold(
                backgroundColor: Colors.transparent,
                body: Text('controls'),
              );
            },
          ),
        ),
      ),
    ),
  );
  return seen;
}

/// The one flat fill the solid layer paints, found by its key.
ColoredBox _solidBox(WidgetTester tester, Color color) {
  final layer = find.byKey(ValueKey(('solid', color)));
  expect(layer, findsOneWidget);
  return tester.widget<ColoredBox>(
    find.descendant(of: layer, matching: find.byType(ColoredBox)),
  );
}

void main() {
  group('solid background', () {
    test('the preference round-trips', () async {
      final prefs = await _prefs({});
      final c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      await c
          .read(playerBackgroundProvider.notifier)
          .set(PlayerBackgroundStyle.solid);
      c.dispose();
      expect(prefs.getString(playerBackgroundPrefKey), 'solid');

      final again = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(again.dispose);
      expect(again.read(playerBackgroundProvider), PlayerBackgroundStyle.solid);
    });

    test('solidBackgroundFor keeps white at 4.5:1 or better', () {
      final covers = [
        ColorScheme.fromSeed(
          seedColor: const Color(0xFFB8E986),
          brightness: Brightness.dark,
          dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
        ),
        ColorScheme.fromSeed(seedColor: const Color(0xFFFFEB3B)),
        ColorScheme.fromSeed(seedColor: const Color(0xFF00AA44)),
      ];
      for (final cover in covers) {
        final c = solidBackgroundFor(cover);
        expect(contrastRatio(Colors.white, c), greaterThanOrEqualTo(4.5));
      }
      final grey = solidBackgroundFor(null);
      expect(grey, const Color(0xFF262626));
      expect(contrastRatio(Colors.white, grey), greaterThanOrEqualTo(4.5));
    });

    testWidgets(
      'without a cover it is one flat dark grey, no gradient or blur',
      (tester) async {
        final prefs = await _prefs({playerBackgroundPrefKey: 'solid'});
        await _pump(tester, prefs: prefs, track: _track());
        await tester.pump(const Duration(milliseconds: 500));

        final box = _solidBox(tester, solidBackgroundFor(null));
        expect(box.color, const Color(0xFF262626));
        expect(
          contrastRatio(Colors.white, box.color),
          greaterThanOrEqualTo(4.5),
        );
        expect(find.byType(ImageFiltered), findsNothing);
        final gradients = [
          for (final d in tester.widgetList<DecoratedBox>(
            find.byType(DecoratedBox),
          ))
            if (d.decoration case BoxDecoration(gradient: final _?)) d,
        ];
        expect(gradients, isEmpty);
        expect(find.text('controls'), findsOneWidget);
      },
    );

    testWidgets('with a cover it is one flat, fitted colour from the cover', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('solid_bg');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cover = File('${dir.path}/cover.jpg')..writeAsBytesSync([0, 1, 2]);
      // A pale, vivid cover: the raw tone would fail white ink.
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFFB8E986),
        brightness: Brightness.dark,
        dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
      );
      final prefs = await _prefs({playerBackgroundPrefKey: 'solid'});
      await _pump(
        tester,
        prefs: prefs,
        track: _track(coverPath: cover.path),
        extra: [coverSchemeProvider.overrideWith((ref, key) async => scheme)],
      );
      await tester.pumpAndSettle();

      final expected = solidBackgroundFor(scheme);
      final box = _solidBox(tester, expected);
      expect(box.color, expected);
      expect(contrastRatio(Colors.white, expected), greaterThanOrEqualTo(4.5));
      expect(find.byType(ImageFiltered), findsNothing);
    });

    testWidgets('solid paints in the Apple and One UI styles too', (
      tester,
    ) async {
      final prefs = await _prefs({playerBackgroundPrefKey: 'solid'});
      await _pump(
        tester,
        prefs: prefs,
        track: _track(),
        theme: AppTheme.buildApple(Brightness.light),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        _solidBox(tester, solidBackgroundFor(null)).color,
        const Color(0xFF262626),
      );

      await _pump(
        tester,
        prefs: prefs,
        track: _track(),
        theme: AppTheme.buildOneUi(Brightness.light),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        _solidBox(tester, solidBackgroundFor(null)).color,
        const Color(0xFF262626),
      );
    });

    testWidgets('Material ink turns white over the solid background', (
      tester,
    ) async {
      final prefs = await _prefs({playerBackgroundPrefKey: 'solid'});
      final seen = await _pump(tester, prefs: prefs, track: _track());
      expect(seen.colorScheme.onSurface, Colors.white);
      expect(seen.colorScheme.onSurfaceVariant, Colors.white);
      expect(seen.textTheme.bodyMedium?.color, Colors.white);
      expect(seen.iconTheme.color, Colors.white);
    });
  });
}
