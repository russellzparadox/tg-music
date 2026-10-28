import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/playback_tuning.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/tuning_providers.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/oneui_style.dart';
import 'package:tg_music/ui/widgets/oneui_dialog.dart';
import 'package:tg_music/ui/widgets/player/apple_player.dart';
import 'package:tg_music/ui/widgets/player/oneui_player.dart';
import 'package:tg_music/ui/widgets/playback_tuning_sheet.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';
import 'package:tg_music/ui/widgets/wavy_seek_bar.dart';

import 'gesture_test_support.dart';

/// WCAG contrast ratio of [fg] on [bg] (both opaque).
double _contrast(Color fg, Color bg) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  double lum(Color c) =>
      0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
  final a = lum(fg), b = lum(bg);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Opens Now Playing from a button under the given theme.
Future<void> _openPlayer(WidgetTester tester, ThemeData theme) async {
  _phone(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerOverrides(
          FakePlayer(),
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

/// The visible card of the dialog on screen.
Finder _dialogCard() => find
    .descendant(of: find.byType(Dialog), matching: find.byType(Material))
    .first;

/// The Material that paints the play circle's fill.
Material _playCircle(WidgetTester tester) => tester.widget<Material>(
  find
      .descendant(
        of: find.byType(OneUiPlayButton),
        matching: find.byType(Material),
      )
      .first,
);

void main() {
  for (final brightness in Brightness.values) {
    final name = brightness == Brightness.dark ? 'dark' : 'light';
    final theme = AppTheme.buildOneUi(brightness);

    testWidgets('One UI $name: Now Playing has the filled white play circle', (
      tester,
    ) async {
      await _openPlayer(tester, theme);

      expect(tester.takeException(), isNull);
      expect(find.byType(AppleScrubber), findsOneWidget);
      // The One UI scrubber replaces the wavy bar.
      expect(find.byType(OneUiSeekBar), findsOneWidget);
      expect(find.byType(WavySeekBar), findsNothing);

      // 64 px filled white circle with a dark glyph.
      expect(find.byType(OneUiPlayButton), findsOneWidget);
      expect(tester.getSize(find.byType(OneUiPlayButton)), const Size(64, 64));
      expect(_playCircle(tester).color, const Color(0xFFFFFFFF));
      final glyph = tester.widget<Icon>(
        find.descendant(
          of: find.byType(OneUiPlayButton),
          matching: find.byType(Icon),
        ),
      );
      expect(glyph.color, OneUiTokens.light.label);
      expect(
        _contrast(glyph.color!, const Color(0xFFFFFFFF)),
        greaterThanOrEqualTo(4.5),
      );

      // Favourite is a heart, not a star.
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
      expect(find.byIcon(Icons.star_border_rounded), findsNothing);
      // Previous and next stay plain glyphs (no circles).
      expect(find.byTooltip('Previous'), findsWidgets);
      expect(find.byTooltip('Next'), findsWidgets);
    });

    testWidgets('One UI $name: queue sheet opens on the elevated surface', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: playerOverrides(
            FakePlayer(),
            queue: [
              makeTrack('1_1', title: 'One'),
              makeTrack('1_2'),
            ],
          ),
          child: MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () => showQueueSheet(context),
                  child: const Text('Open queue'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open queue'));
      await tester.pumpAndSettle();

      expect(find.byType(QueueSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
      final sheet = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Material),
            )
            .first,
      );
      // The One UI player is dark whatever the app brightness (PLAYER-01), so
      // its queue is the dark elevated surface.
      expect(sheet.color, OneUiTokens.dark.elevated);
    });

    testWidgets('One UI $name: playback tuning chips read on their fill', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tuningSettingsProvider.overrideWith(
              (ref) => Stream.value(TuningSettings.defaults),
            ),
          ],
          child: MaterialApp(
            theme: theme,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: FilledButton(
                  onPressed: () => showPlaybackTuningSheet(context, ref),
                  child: const Text('Open tuning'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open tuning'));
      await tester.pumpAndSettle();

      expect(find.byType(PlaybackTuningSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
      final chips = find.byType(ChoiceChip);
      expect(chips, findsNWidgets(speedPresets.length));
      for (final preset in speedPresets) {
        final label = find.text(presetLabel(preset));
        // Label colour: the text's resolved style.
        final text = tester.renderObject<RenderParagraph>(label);
        final fg = text.text.style!.color!;
        // Fill: the decoration of the chip's Ink.
        final ink = tester.widget<Ink>(
          find.ancestor(of: label, matching: find.byType(Ink)).first,
        );
        final bg = (ink.decoration as ShapeDecoration).color!;
        expect(
          _contrast(fg, bg),
          greaterThanOrEqualTo(4.5),
          reason: '${presetLabel(preset)} label $fg on chip $bg',
        );
      }
    });

    testWidgets('One UI $name: dialogs sit at the bottom of the screen', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showAppDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('Remove?'),
                    content: const Text('This cannot be undone.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();

      // The card is the Material inside the Dialog (the Dialog box itself
      // fills the screen). The view is 360 x 800.
      final rect = tester.getRect(_dialogCard());
      // 12 px margin from the bottom edge, sitting in the lower half.
      expect(rect.bottom, closeTo(800 - 12, 0.5));
      expect(rect.top, greaterThan(400));
      expect(rect.center.dx, closeTo(180, 0.5));
    });
  }

  testWidgets('a dialog without One UI stays centred', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showAppDialog<void>(
                context: context,
                builder: (_) => const AlertDialog(
                  title: Text('Remove?'),
                  content: Text('This cannot be undone.'),
                ),
              ),
              child: const Text('Open dialog'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();

    final rect = tester.getRect(_dialogCard());
    expect(rect.center.dy, closeTo(400, 1));
  });
}
