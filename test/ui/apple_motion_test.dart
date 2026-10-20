import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sleep_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/cover_palette.dart';
import 'package:tg_music/ui/widgets/glass/liquid_glass.dart';
import 'package:tg_music/ui/widgets/player/apple_player.dart';
import 'package:tg_music/ui/widgets/player/beat_animation_setting.dart';
import 'package:tg_music/ui/widgets/player_background.dart';

import 'gesture_test_support.dart';

class _Player extends FakePlayer {
  @override
  Future<void> seek(Duration position) async {}
}

final _apple = AppTheme.buildApple(Brightness.dark);
final _material = AppTheme.build(AppTheme.fallbackScheme(Brightness.light));

List<Override> _overrides(
  _Player player, {
  bool playing = false,
  bool favorite = false,
}) {
  final tracks = [
    makeTrack('1_1', title: 'One').copyWith(favorite: favorite),
    makeTrack('1_2', title: 'Two'),
  ];
  return [
    playerServiceProvider.overrideWithValue(player),
    // The beat effect ticks while playing and adds its own scale: off here.
    beatEffectOnProvider.overrideWithValue(false),
    playerStateProvider.overrideWithValue(
      PlayerSnapshot(
        queue: tracks,
        index: 0,
        playing: playing,
        duration: tracks[0].duration,
        nextTrack: tracks[1],
      ),
    ),
    trackByIdProvider.overrideWith((ref, id) async => tracks[0]),
    sleepTimerStateProvider.overrideWith(
      (ref) => Stream.value(const SleepTimerState.off()),
    ),
    lyricsProvider.overrideWith((ref, req) async => null),
  ];
}

Widget _app(List<Override> overrides, ThemeData theme) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(theme: theme, home: const NowPlayingScreen()),
);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  tearDown(() => debugForceAmbientMotion = false);

  group('Now Playing glass and motion', () {
    testWidgets('Apple: controls are Liquid Glass; Material has none', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(_Player()), _apple));
      await tester.pumpAndSettle();

      // favourite, more, lyrics, transitions, sleep, tuning, queue + format
      // badge.
      expect(find.byType(LiquidGlass), findsAtLeastNWidgets(8));
      expect(find.byKey(const ValueKey('quality-badge')), findsOneWidget);
      for (final tooltip in [
        'Add to favorites',
        'More',
        'Lyrics',
        'Crossfade and gapless',
        'Sleep timer',
        'Playback speed and tuning',
        'Up next',
      ]) {
        expect(
          find.ancestor(
            of: find.byTooltip(tooltip),
            matching: find.byType(LiquidGlass),
          ),
          findsNothing,
          reason: 'glass is inside the tooltip target: $tooltip',
        );
        expect(
          find.descendant(
            of: find.byTooltip(tooltip),
            matching: find.byType(LiquidGlass),
          ),
          findsOneWidget,
          reason: tooltip,
        );
      }

      await tester.pumpWidget(_app(_overrides(_Player()), _material));
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlass), findsNothing);
    });

    testWidgets('Apple: an active favourite is brighter glass', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(_Player()), _apple));
      await tester.pumpAndSettle();
      bool pressed(String tooltip) => tester
          .widget<LiquidGlass>(
            find.descendant(
              of: find.byTooltip(tooltip),
              matching: find.byType(LiquidGlass),
            ),
          )
          .pressed;
      expect(pressed('Add to favorites'), isFalse);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(_overrides(_Player(), favorite: true), _apple),
      );
      await tester.pumpAndSettle();
      expect(pressed('Remove from favorites'), isTrue);
    });

    testWidgets('Apple: artwork springs down when paused and back up', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(_Player()), _apple));
      await tester.pumpAndSettle();
      double scaleNow() => tester
          .widget<Transform>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('art-scale')),
                  matching: find.byType(Transform),
                )
                .first,
          )
          .transform
          .storage[0];
      expect(scaleNow(), closeTo(0.85, 1e-6));

      await tester.pumpWidget(
        _app(_overrides(_Player(), playing: true), _apple),
      );
      await tester.pump(const Duration(milliseconds: 120));
      final mid = scaleNow();
      expect(mid, greaterThan(0.85));
      // Overshoots past 1 on the way (iOS-like bounce), then settles.
      var peak = mid;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (scaleNow() > peak) peak = scaleNow();
      }
      expect(peak, greaterThan(1.0));
      await tester.pumpAndSettle();
      expect(scaleNow(), closeTo(1, 1e-3));
    });

    testWidgets('Apple: pressing a transport glyph flashes a glass circle', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(_Player()), _apple));
      await tester.pumpAndSettle();
      int flashes() => tester
          .widgetList<PressFlash>(find.byType(PressFlash))
          .where((f) => f.down)
          .length;
      expect(flashes(), 0);
      final g = await tester.startGesture(
        tester.getCenter(find.byTooltip('Next')),
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(flashes(), 1);
      await g.up();
      await tester.pumpAndSettle();
      expect(flashes(), 0);
    });

    testWidgets('Apple: touching the scrubber slides the time labels apart', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(_Player()), _apple));
      await tester.pumpAndSettle();
      List<double> shifts() => tester
          .widgetList<AnimatedSlide>(find.byType(AnimatedSlide))
          .map((s) => s.offset.dx)
          .toList();
      expect(shifts(), [0, 0]);
      final g = await tester.startGesture(
        tester.getCenter(find.byType(AppleScrubber)) - const Offset(0, 12),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(shifts()[0], lessThan(0));
      expect(shifts()[1], greaterThan(0));
      await g.up();
      await tester.pumpAndSettle();
      expect(shifts(), [0, 0]);
    });
  });

  group('Directional artwork switch', () {
    Widget host(String key, int dir) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 200,
          height: 40,
          child: DirectionalSwitcher(
            contentKey: key,
            direction: dir,
            animate: true,
            child: Text(key, textDirection: TextDirection.ltr),
          ),
        ),
      ),
    );

    testWidgets('next slides the new content in from the right', (
      tester,
    ) async {
      await tester.pumpWidget(host('a', 1));
      await tester.pumpWidget(host('b', 1));
      await tester.pump(const Duration(milliseconds: 60));
      // Both are on screen mid-way: old leaves left, new arrives from right.
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      final a = tester.getCenter(find.text('a')).dx;
      final b = tester.getCenter(find.text('b')).dx;
      expect(a, lessThan(b));
      await tester.pumpAndSettle();
      expect(find.text('a'), findsNothing);
      expect(tester.getCenter(find.text('b')).dx, closeTo(400, 1));
    });

    testWidgets('previous slides the new content in from the left', (
      tester,
    ) async {
      await tester.pumpWidget(host('a', -1));
      await tester.pumpWidget(host('b', -1));
      await tester.pump(const Duration(milliseconds: 60));
      expect(
        tester.getCenter(find.text('b')).dx,
        lessThan(tester.getCenter(find.text('a')).dx),
      );
      await tester.pumpAndSettle();
    });
  });

  group('Marquee and animated background', () {
    testWidgets('a long title glides sideways; a short one stays', (
      tester,
    ) async {
      debugForceAmbientMotion = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SizedBox(
              width: 100,
              child: Column(
                children: [
                  AppleMarquee(
                    text: 'A very long song title that cannot fit',
                    style: TextStyle(fontSize: 14),
                  ),
                  AppleMarquee(text: 'Hi', style: TextStyle(fontSize: 14)),
                ],
              ),
            ),
          ),
        ),
      );
      double shift() => tester
          .widget<Transform>(
            find
                .descendant(
                  of: find.byType(AppleMarquee).first,
                  matching: find.byType(Transform),
                )
                .first,
          )
          .transform
          .getTranslation()
          .x;
      expect(shift(), 0);
      await tester.pump(const Duration(seconds: 5));
      expect(shift(), lessThan(-10));
      expect(
        find.descendant(
          of: find.byType(AppleMarquee).last,
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
      // Not under the test binding's default: no endless ticker.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no endless motion by default in tests', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 100,
            child: AppleMarquee(
              text: 'A very long song title that cannot fit',
              style: TextStyle(fontSize: 14),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    });

    Future<void> pumpBackground(
      WidgetTester tester, {
      bool reduce = false,
      bool tickers = true,
    }) async {
      final dir = Directory.systemTemp.createTempSync('cover');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cover = File('${dir.path}/c.jpg')..writeAsBytesSync([0]);
      final track = makeTrack('1_1').copyWith(coverPath: cover.path);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coverSchemeProvider.overrideWith(
              (ref, key) async => ColorScheme.fromSeed(
                seedColor: Colors.teal,
                brightness: Brightness.dark,
              ),
            ),
          ],
          child: MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: MaterialApp(
              theme: _apple,
              home: TickerMode(
                enabled: tickers,
                child: PlayerBackground(
                  track: track,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('colour blobs drift, and stop with reduce motion', (
      tester,
    ) async {
      debugForceAmbientMotion = true;
      await pumpBackground(tester);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter.runtimeType.toString() == '_BlobPainter',
        ),
        findsOneWidget,
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);

      await pumpBackground(tester, reduce: true);
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('the drift pauses when the screen is not visible', (
      tester,
    ) async {
      debugForceAmbientMotion = true;
      await pumpBackground(tester, tickers: false);
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
    });
  });
}
