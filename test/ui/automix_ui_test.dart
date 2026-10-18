import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/player/automix.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';
import 'package:tg_music/ui/widgets/transitions_sheet.dart';

import 'gesture_test_support.dart';

ThemeData get _theme =>
    AppTheme.build(AppTheme.fallbackScheme(Brightness.light));

Future<void> _openSheet(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => showTransitionsSheet(context),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FadePrefs.mixStyle = MixStyle.dj;
    FadePrefs.nextSong = NextSongMode.followQueue;
  });

  testWidgets('the sheet explains AutoMix and shows its options only when on', (
    tester,
  ) async {
    await FadePrefs.set(FadeLength.s4);
    await _openSheet(tester);
    expect(find.text('Song transitions'), findsOneWidget);
    expect(find.textContaining('Blends songs on the beat'), findsOneWidget);
    expect(find.text('Style'), findsNothing);
    expect(find.text('Next song'), findsNothing);

    await tester.tap(find.text('AutoMix'));
    await tester.pumpAndSettle();
    expect(FadePrefs.current, FadeLength.automix);
    expect(find.text('Style'), findsOneWidget);
    expect(find.text('Next song'), findsOneWidget);
    expect(find.textContaining('phrase break'), findsOneWidget);

    await tester.tap(find.text('Smooth'));
    await tester.pumpAndSettle();
    expect(FadePrefs.mixStyle, MixStyle.smooth);
    expect(find.textContaining('last seconds'), findsOneWidget);

    await tester.ensureVisible(find.text('AutoMix picks'));
    await tester.tap(find.text('AutoMix picks'));
    await tester.pumpAndSettle();
    expect(FadePrefs.nextSong, NextSongMode.autoMixChoose);
    expect(find.textContaining('best-fitting'), findsOneWidget);

    await tester.ensureVisible(find.text('Crossfade 8 s'));
    await tester.tap(find.text('Crossfade 8 s'));
    await tester.pumpAndSettle();
    expect(FadePrefs.current, FadeLength.s8);
    expect(find.text('Style'), findsNothing);
  });

  test('the settings row names the style', () {
    FadePrefs.mixStyle = MixStyle.dj;
    expect(transitionLabel(FadeLength.automix), 'AutoMix · DJ');
    FadePrefs.mixStyle = MixStyle.smooth;
    expect(transitionLabel(FadeLength.automix), 'AutoMix · Smooth');
    expect(transitionLabel(FadeLength.off), 'Off');
    expect(transitionLabel(FadeLength.s2), 'Crossfade 2 s');
  });

  testWidgets('the queue tags AutoMix picks', (tester) async {
    final queue = [
      makeTrack('1_1', title: 'One'),
      makeTrack('1_2', title: 'Two'),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: playerOverrides(
          FakePlayer(),
          queue: queue,
          autoMixPicks: {'1_2'},
        ),
        child: MaterialApp(
          theme: _theme,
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
    expect(find.textContaining('AutoMix pick'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('the AutoMix chip fades in during a mix and out after', (
    tester,
  ) async {
    Future<void> show(bool mixing) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: playerOverrides(FakePlayer(), mixing: mixing),
          child: MaterialApp(
            theme: _theme,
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
    }

    await show(false);
    expect(find.text('AutoMix'), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    await show(true);
    expect(find.text('AutoMix'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
  });
}
