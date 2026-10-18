import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/playback_tuning.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/tuning_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/playback_tuning_button.dart';
import 'package:tg_music/ui/widgets/playback_tuning_sheet.dart';

class _RecordingPlayer extends Fake implements PlayerService {
  final calls = <String>[];
  @override
  GainResolver? gainResolver;
  @override
  Future<void> setSpeed(double v) async => calls.add('speed $v');
  @override
  Future<void> setPitch(double v) async => calls.add('pitch $v');
  @override
  Future<void> setSkipSilence(bool on) async => calls.add('skip $on');
  @override
  Future<void> setNormalize(bool on) async => calls.add('normalize $on');
}

Future<double?> _noGain(Track t) async => null;

void main() {
  late SharedPreferences prefs;
  late _RecordingPlayer player;
  late PlaybackTuning tuning;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    player = _RecordingPlayer();
    tuning = PlaybackTuning(prefs, player, gainResolver: _noGain);
    await tuning.applySaved();
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Widget app({double textScale = 1.0}) => ProviderScope(
    overrides: [playbackTuningProvider.overrideWithValue(tuning)],
    child: MaterialApp(
      theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const Scaffold(body: Center(child: PlaybackTuningButton())),
    ),
  );

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Playback speed and tuning'));
    await tester.pumpAndSettle();
  }

  TextButton resetButton(WidgetTester tester) =>
      tester.widget<TextButton>(find.widgetWithText(TextButton, 'Reset'));

  /// Fill of the round Now Playing button (tonal circle, brighter when on).
  Color? buttonFill(WidgetTester tester) =>
      (tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: find.byType(PlaybackTuningButton),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration)
          .color;

  test('labels', () {
    expect(rateLabel(1.25), '1.25×');
    expect(presetLabel(1.0), '1×');
    expect(presetLabel(1.5), '1.5×');
    expect(presetLabel(0.75), '0.75×');
    expect(semitoneLabel(1.0), '0.0 semitones');
    expect(semitoneLabel(2.0), '+12.0 semitones');
    expect(semitoneLabel(0.5), '-12.0 semitones');
  });

  testWidgets('sheet shows defaults and Reset is disabled', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openSheet(tester);

    expect(find.text('Playback tuning'), findsOneWidget);
    expect(find.text('1.00×'), findsNWidgets(2)); // speed and pitch
    expect(find.text('0.0 semitones'), findsOneWidget);
    expect(find.text('Skip silence'), findsOneWidget);
    expect(find.text('Normalize volume'), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(2));
    expect(resetButton(tester).onPressed, isNull);
  });

  testWidgets('1.5x chip persists, styles the button, Reset restores', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final defaultFill = buttonFill(tester);
    await openSheet(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, '1.5×'));
    await tester.pumpAndSettle();
    expect(prefs.getDouble(PlaybackTuning.speedKey), 1.5);
    expect(tuning.settings.speed, 1.5);
    expect(player.calls, contains('speed 1.5'));
    expect(find.text('1.50×'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1.5×'))
          .selected,
      isTrue,
    );
    expect(resetButton(tester).onPressed, isNotNull);

    // The Now Playing button turns filled tonal behind the sheet.
    expect(buttonFill(tester), isNot(defaultFill));

    await tester.ensureVisible(find.widgetWithText(TextButton, 'Reset'));
    await tester.tap(find.widgetWithText(TextButton, 'Reset'));
    await tester.pumpAndSettle();
    expect(tuning.settings, TuningSettings.defaults);
    expect(prefs.getDouble(PlaybackTuning.speedKey), 1.0);
    expect(resetButton(tester).onPressed, isNull);
  });

  testWidgets('switches persist', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openSheet(tester);
    await tester.tap(find.text('Skip silence'));
    await tester.pumpAndSettle();
    expect(prefs.getBool(PlaybackTuning.skipSilenceKey), isTrue);
    expect(player.calls, contains('skip true'));
  });

  testWidgets('speed slider has a spoken label and value', (tester) async {
    phone(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openSheet(tester);
    final speed = tester.widget<Slider>(find.byType(Slider).first);
    expect(speed.semanticFormatterCallback!(1.25), 'Speed, 1.25 times');
    final pitch = tester.widget<Slider>(find.byType(Slider).last);
    expect(pitch.semanticFormatterCallback!(1.0), 'Pitch, 1.00 times');
    handle.dispose();
  });

  testWidgets('no overflow at 360 dp and text scale 1.3', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(textScale: 1.3));
    await tester.pumpAndSettle();
    await openSheet(tester);
    expect(tester.takeException(), isNull);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Reset'), findsOneWidget);
  });
}
