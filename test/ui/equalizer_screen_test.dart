import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/player/audio_effects.dart';
import 'package:tg_music/state/effects_providers.dart';
import 'package:tg_music/ui/screens/equalizer_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

/// Records what the screen asks for instead of touching a real AudioPlayer.
class _FakeEffects extends AudioEffects {
  _FakeEffects(super.prefs, this._fixed);

  final EqSettings _fixed;
  EqSettings? lastSaved;

  @override
  EqSettings get settings => _fixed;

  @override
  Future<void> apply(EqSettings s) async {}

  @override
  Future<void> update(EqSettings s) async => lastSaved = s;
}

const _fiveBands = EqBands(
  minDb: -15,
  maxDb: 15,
  centerHz: [60, 230, 910, 3600, 14000],
);

Future<_FakeEffects> _pump(
  WidgetTester tester, {
  required EqSettings settings,
  EqBands? bands = _fiveBands,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final fake = _FakeEffects(prefs, settings);
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        audioEffectsProvider.overrideWithValue(fake),
        eqBandsProvider.overrideWith((ref) async => bands),
      ],
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: const EqualizerScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  testWidgets(
    'shows the unsupported message when the device has no equalizer',
    (tester) async {
      await _pump(tester, settings: EqSettings.defaults, bands: null);
      expect(
        find.text("Equalizer isn't available on this device"),
        findsOneWidget,
      );
      // Only the loudness slider; no band sliders.
      expect(find.byType(Slider), findsOneWidget);
    },
  );

  testWidgets('sliders are disabled until the equalizer is turned on', (
    tester,
  ) async {
    await _pump(tester, settings: EqSettings.defaults);
    expect(find.text('Turn the equalizer on to adjust'), findsOneWidget);
    final band = tester.widget<Slider>(find.byType(Slider).first);
    expect(band.onChanged, isNull);
  });

  testWidgets('choosing a preset moves the sliders and saves it', (
    tester,
  ) async {
    final fake = await _pump(
      tester,
      settings: const EqSettings(
        enabled: true,
        preset: 'flat',
        bandGains: [0, 0, 0, 0, 0],
        loudnessDb: 0,
      ),
    );

    await tester.ensureVisible(find.text('Rock'));
    await tester.tap(find.text('Rock'));
    await tester.pumpAndSettle();

    final values = [
      for (var i = 0; i < 5; i++)
        tester.widget<Slider>(find.byType(Slider).at(i)).value,
    ];
    expect(values, [4, 2, -1, 2, 4]);
    expect(fake.lastSaved?.preset, 'rock');
    expect(fake.lastSaved?.bandGains, [4, 2, -1, 2, 4]);
  });
}
