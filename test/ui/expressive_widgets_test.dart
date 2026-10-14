import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/expressive_play_button.dart';
import 'package:tg_music/ui/widgets/wavy_seek_bar.dart';

Widget _host({required ThemeMode mode, required Widget child}) => MaterialApp(
      theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      darkTheme: AppTheme.build(AppTheme.fallbackScheme(Brightness.dark)),
      themeMode: mode,
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('WavySeekBar and ExpressivePlayButton render in ${mode.name} theme',
        (tester) async {
      var taps = 0;
      double? seeked;
      var playing = false;

      await tester.pumpWidget(_host(
        mode: mode,
        child: StatefulBuilder(
          builder: (context, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 320,
                child: WavySeekBar(
                  value: 30,
                  max: 100,
                  playing: playing,
                  onChanged: (_) {},
                  onChangeEnd: (v) => seeked = v,
                ),
              ),
              ExpressivePlayButton(
                playing: playing,
                onPressed: () => setState(() {
                  taps++;
                  playing = !playing;
                }),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);

      // Play/pause toggles and the wave keeps animating without errors.
      await tester.tap(find.byType(ExpressivePlayButton));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(taps, 1);
      expect(find.byIcon(Icons.pause), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tapping the seek bar reports a value near the tapped position (50%).
      final topLeft = tester.getTopLeft(find.byType(WavySeekBar));
      await tester.tapAt(topLeft + const Offset(160, 24));
      await tester.pump();
      expect(seeked, isNotNull);
      expect(seeked!, closeTo(50, 1));

      // Pausing flattens the wave without errors.
      await tester.tap(find.byType(ExpressivePlayButton));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
