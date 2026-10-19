import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/audio/track_analysis.dart';
import 'package:tg_music/state/analysis_providers.dart';
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/player/beat_animation_setting.dart';
import 'package:tg_music/ui/widgets/player/beat_effects.dart';
import 'package:tg_music/ui/widgets/player/oneui_player.dart';
import 'package:tg_music/ui/widgets/wavy_seek_bar.dart';

import 'gesture_test_support.dart';

class _BeatOff extends BeatAnimationNotifier {
  @override
  bool build() => false;
}

class _EffectsOff extends EffectsLevelNotifier {
  @override
  EffectsLevel build() => EffectsLevel.off;
}

final _analysis = TrackAnalysis(
  bpm: 120,
  bpmConfidence: 1,
  beatMs: 500,
  firstBeatMs: 0,
  startMs: 0,
  endMs: 180000,
  introEndMs: 0,
  outroStartMs: 170000,
  loudnessDb: -10,
  durationMs: 180000,
  phrases: [AnalysisPhrase(0, 0.8)],
);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Opens Now Playing under [theme] with the beat setting in the given state.
Future<void> _openPlayer(
  WidgetTester tester,
  ThemeData theme, {
  bool beatOn = true,
  bool effectsOff = false,
}) async {
  _phone(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerOverrides(
          FakePlayer(),
          beatEffects: true,
          queue: [
            makeTrack('1_1', title: 'One'),
            makeTrack('1_2', title: 'Two'),
          ],
        ),
        lyricsProvider.overrideWith((ref, req) async => null),
        beatAnalysisProvider.overrideWith((ref, id) async => _analysis),
        if (!beatOn) beatAnimationProvider.overrideWith(_BeatOff.new),
        if (effectsOff) effectsLevelProvider.overrideWith(_EffectsOff.new),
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

void main() {
  group('Apple style', () {
    testWidgets('builds the artwork beat effect', (tester) async {
      await _openPlayer(tester, AppTheme.buildApple(Brightness.dark));
      expect(find.byType(BeatArtwork), findsOneWidget);
    });

    testWidgets('no beat effect when the setting is off', (tester) async {
      await _openPlayer(
        tester,
        AppTheme.buildApple(Brightness.dark),
        beatOn: false,
      );
      expect(find.byType(BeatArtwork), findsNothing);
    });

    testWidgets('no beat effect when Effects is off', (tester) async {
      await _openPlayer(
        tester,
        AppTheme.buildApple(Brightness.dark),
        effectsOff: true,
      );
      expect(find.byType(BeatArtwork), findsNothing);
    });
  });

  group('Material style', () {
    testWidgets(
      'builds the halo behind the play button, wavy bar follows energy',
      (tester) async {
        await _openPlayer(
          tester,
          AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        );
        expect(find.byType(BeatHalo), findsOneWidget);
        final wavy = tester.widget<WavySeekBar>(find.byType(WavySeekBar));
        expect(wavy.energy, closeTo(0.8, 1e-9));
      },
    );

    testWidgets('no halo when the setting is off', (tester) async {
      await _openPlayer(
        tester,
        AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        beatOn: false,
      );
      expect(find.byType(BeatHalo), findsNothing);
      final wavy = tester.widget<WavySeekBar>(find.byType(WavySeekBar));
      expect(wavy.energy, isNull);
    });

    testWidgets('no halo when Effects is off', (tester) async {
      await _openPlayer(
        tester,
        AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        effectsOff: true,
      );
      expect(find.byType(BeatHalo), findsNothing);
    });
  });

  group('One UI style', () {
    testWidgets('builds the rings behind the play circle', (tester) async {
      await _openPlayer(tester, AppTheme.buildOneUi(Brightness.dark));
      expect(find.byType(BeatRings), findsOneWidget);
      expect(find.byType(OneUiPlayButton), findsOneWidget);
    });

    testWidgets('no rings when the setting is off', (tester) async {
      await _openPlayer(
        tester,
        AppTheme.buildOneUi(Brightness.dark),
        beatOn: false,
      );
      expect(find.byType(BeatRings), findsNothing);
      expect(find.byType(OneUiPlayButton), findsOneWidget);
    });

    testWidgets('no rings when Effects is off', (tester) async {
      await _openPlayer(
        tester,
        AppTheme.buildOneUi(Brightness.dark),
        effectsOff: true,
      );
      expect(find.byType(BeatRings), findsNothing);
    });
  });
}
