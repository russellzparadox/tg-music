import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/expressive_play_button.dart';
import 'package:tg_music/ui/widgets/glass/liquid_glass.dart';
import 'package:tg_music/ui/widgets/player/apple_player.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';
import 'package:tg_music/ui/widgets/wavy_seek_bar.dart';

import 'gesture_test_support.dart';

class _Player extends FakePlayer {
  bool? shuffled;
  int repeats = 0;
  int? skipped;

  @override
  Future<void> setShuffle(bool on) async => shuffled = on;

  @override
  void shuffleUpcoming() => shuffled = true;

  @override
  Future<void> cycleRepeat() async => repeats++;

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> skipTo(int index) async => skipped = index;
}

Future<void> _openPlayer(
  WidgetTester tester,
  _Player player, {
  required ThemeData theme,
}) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerOverrides(
          player,
          queue: [
            makeTrack('1_1', title: 'One'),
            makeTrack('1_2', title: 'Two'),
          ],
        ),
        lyricsProvider.overrideWith((ref, req) async => null),
      ],
      child: MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => openNowPlaying(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  expect(find.byType(NowPlayingScreen), findsOneWidget);
}

final _apple = AppTheme.buildApple(Brightness.dark);
final _material = AppTheme.build(AppTheme.fallbackScheme(Brightness.light));

void main() {
  group('Now Playing', () {
    testWidgets('Apple: info, capsule scrubber with times, bottom row', (
      tester,
    ) async {
      await _openPlayer(tester, _Player(), theme: _apple);

      expect(find.text('One'), findsOneWidget);
      expect(find.text('Fake Artist'), findsOneWidget);
      expect(find.byType(AppleScrubber), findsOneWidget);
      expect(find.byKey(const ValueKey('capsule-track')), findsOneWidget);
      expect(find.text('0:00'), findsOneWidget);
      expect(find.text('-3:00'), findsOneWidget);
      // Format badge between the times (the fake file is an mp3).
      expect(find.text('MP3'), findsOneWidget);
      for (final tooltip in ['Previous', 'Next', 'Lyrics', 'Up next']) {
        expect(find.byTooltip(tooltip), findsWidgets);
      }
      // Shuffle and repeat live in the queue in this style.
      expect(find.byTooltip('Shuffle'), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Apple: artwork shrinks to 85 % while paused', (tester) async {
      await _openPlayer(tester, _Player(), theme: _apple);

      // playerOverrides builds a paused snapshot.
      final scale = tester.widget<SpringScale>(
        find.byKey(const ValueKey('art-scale')),
      );
      expect(scale.scale, 0.85);
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Apple: the scrubber grows while dragged', (tester) async {
      await _openPlayer(tester, _Player(), theme: _apple);
      double height() => tester
          .widget<AnimatedContainer>(
            find.byKey(const ValueKey('capsule-track')),
          )
          .constraints!
          .maxHeight;

      expect(height(), 4);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(WavySeekBar)),
      );
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 200));
      expect(height(), 10);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));
      expect(height(), 4);
      await tester.pump(const Duration(milliseconds: 100));
    });

    for (final entry in {'Apple': _apple, 'Material': _material}.entries) {
      testWidgets('${entry.key}: the lyrics button opens the lyrics page', (
        tester,
      ) async {
        await _openPlayer(tester, _Player(), theme: entry.value);

        await tester.tap(find.byTooltip('Lyrics'));
        // The lyrics route is not opaque, so Now Playing keeps animating
        // under it and pumpAndSettle would never return: pump a fixed time.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.byType(LyricsScreen), findsOneWidget);
        // Missing lyrics: the empty state and the controls are there.
        expect(find.text('No lyrics found'), findsOneWidget);
        expect(find.byTooltip('Lyrics source'), findsOneWidget);
        // Now Playing is still on screen beneath the (not opaque) lyrics page,
        // so its own Next button is there too: look inside the lyrics page.
        expect(
          find.descendant(
            of: find.byType(LyricsScreen),
            matching: find.byTooltip('Next'),
          ),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 100));
      });
    }
  });

  group('Apple queue', () {
    testWidgets('Playing Next with shuffle and repeat buttons', (tester) async {
      final player = _Player();
      await _openPlayer(tester, player, theme: _apple);

      await tester.tap(find.byTooltip('Up next'));
      await tester.pumpAndSettle();

      expect(find.byType(QueueSheet), findsOneWidget);
      expect(find.text('Up next'), findsOneWidget);
      expect(find.text('Two'), findsOneWidget);

      await tester.tap(find.byTooltip('Shuffle'));
      await tester.tap(find.byTooltip('Repeat off'));
      await tester.pump();
      expect(player.shuffled, isTrue);
      expect(player.repeats, 1);

      await tester.tap(find.text('Two'));
      await tester.pump();
      expect(player.skipped, 1);
      await tester.pump(const Duration(milliseconds: 100));
    });
  });

  testWidgets(
    'Material Now Playing has the Apple layout with Material visuals',
    (tester) async {
      await _openPlayer(tester, _Player(), theme: _material);

      // Same elements as the Apple page: grabber, left-aligned title and artist
      // with the favourite and more buttons on the right, the scrubber with the
      // elapsed and remaining times under it, transport, bottom row.
      expect(find.byType(AppleGrabber), findsOneWidget);
      expect(find.text('Now playing'), findsNothing);
      expect(find.byType(AppleScrubber), findsOneWidget);
      expect(find.text('0:00'), findsOneWidget);
      expect(find.text('-3:00'), findsOneWidget);
      expect(find.text('MP3'), findsOneWidget);
      // Material visuals: the wavy seek bar (no Apple capsule), M3 transport.
      expect(find.byKey(const ValueKey('capsule-track')), findsNothing);
      expect(find.byType(WavySeekBar), findsOneWidget);
      expect(find.byType(ExpressivePlayButton), findsOneWidget);
      expect(find.byType(LiquidGlass), findsNothing);

      Offset at(Finder f) => tester.getCenter(f);
      final title = at(find.text('One'));
      final artist = at(find.text('Fake Artist'));
      final favourite = at(find.byTooltip('Add to favorites'));
      final more = at(find.byTooltip('More'));
      final scrubber = at(find.byType(WavySeekBar));
      final elapsed = at(find.text('0:00'));
      final remaining = at(find.text('-3:00'));
      final previous = at(find.byTooltip('Previous'));
      final play = at(find.byType(ExpressivePlayButton));
      final next = at(find.byTooltip('Next'));
      final lyrics = at(find.byTooltip('Lyrics'));
      final transitions = at(find.byTooltip('Crossfade and gapless'));
      final sleep = at(find.byTooltip('Sleep timer'));
      final tuning = at(find.byTooltip('Playback speed and tuning'));
      final queue = at(find.byTooltip('Up next'));

      // Title over artist, both to the left of the favourite and more buttons.
      expect(title.dy, lessThan(artist.dy));
      expect(title.dx, lessThan(favourite.dx));
      expect(favourite.dx, lessThan(more.dx));
      // Times sit under the scrubber, elapsed left and remaining right.
      expect(elapsed.dy, greaterThan(scrubber.dy));
      expect(elapsed.dx, lessThan(remaining.dx));
      // Previous, play, next centered in one row under the scrubber.
      expect(previous.dx, lessThan(play.dx));
      expect(play.dx, lessThan(next.dx));
      expect(play.dx, closeTo(180, 1));
      expect(play.dy, greaterThan(elapsed.dy));
      // Bottom row: lyrics, transitions, sleep, tuning, queue, left to right.
      expect(lyrics.dy, greaterThan(play.dy));
      expect(lyrics.dx, lessThan(transitions.dx));
      expect(transitions.dx, lessThan(sleep.dx));
      expect(sleep.dx, lessThan(tuning.dx));
      expect(tuning.dx, lessThan(queue.dx));
      expect(queue.dy, closeTo(lyrics.dy, 1));

      // Shuffle and repeat live in the queue, as in the Apple style.
      expect(find.byTooltip('Shuffle'), findsNothing);
      expect(find.byTooltip('Repeat off'), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
    },
  );
}
