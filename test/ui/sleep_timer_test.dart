import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/state/sleep_providers.dart';
import 'package:tg_music/ui/widgets/player/apple_player.dart';
import 'package:tg_music/ui/widgets/sleep_timer_button.dart';

/// Minimal player for the widget tests: volume, pause and snapshots only.
class FakePlayer implements PlayerService {
  final StreamController<PlayerSnapshot> _events =
      StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _snap = const PlayerSnapshot(
    playing: true,
    duration: Duration(minutes: 3),
  );

  @override
  bool stopAfterCurrentTrack = false;
  @override
  double volume = 1.0;

  @override
  Stream<PlayerSnapshot> get snapshots => Stream.multi((controller) {
    controller.add(_snap);
    final sub = _events.stream.listen(controller.add);
    controller.onCancel = sub.cancel;
  });

  @override
  PlayerSnapshot get snapshot => _snap;

  @override
  Future<void> setVolume(double v) async => volume = v;

  @override
  Future<void> pause() async {
    _snap = PlayerSnapshot(duration: _snap.duration, position: _snap.position);
    _events.add(_snap);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class SleepTestClock {
  DateTime now = DateTime(2026, 10, 14, 22);
}

Future<void> advance(
  WidgetTester tester,
  SleepTestClock clock,
  Duration d,
) async {
  const step = Duration(milliseconds: 250);
  var left = d;
  while (left > Duration.zero) {
    final s = left < step ? left : step;
    clock.now = clock.now.add(s);
    await tester.pump(s);
    left -= s;
  }
}

/// The button in the same Row shape as the Now Playing secondary controls.
Future<SleepTimerService> pumpButton(
  WidgetTester tester,
  SleepTestClock clock, {
  Size size = const Size(360, 640),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);

  final service = SleepTimerService(FakePlayer(), now: () => clock.now);
  addTearDown(service.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [sleepTimerServiceProvider.overrideWithValue(service)],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: size.width,
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(onPressed: null, icon: Icon(Icons.shuffle_rounded)),
                SleepTimerButton(),
                IconButton(
                  onPressed: null,
                  icon: Icon(Icons.queue_music_rounded),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return service;
}

void main() {
  testWidgets('off: icon button opens a sheet with seven options', (
    tester,
  ) async {
    final clock = SleepTestClock();
    await pumpButton(tester, clock);

    expect(find.byTooltip('Sleep timer'), findsOneWidget);
    await tester.tap(find.byTooltip('Sleep timer'));
    await tester.pumpAndSettle();

    expect(find.text('Sleep timer'), findsOneWidget);
    // One check row per option, as in the Apple style.
    expect(find.byType(AppleCheckRow), findsNWidgets(7));
    expect(find.text('5 minutes'), findsOneWidget);
    expect(find.text('60 minutes'), findsOneWidget);
    expect(find.text('End of track'), findsOneWidget);
    expect(find.text('Turn off timer'), findsNothing);
  });

  testWidgets('choosing a duration shows the pill with mm:ss and counts down', (
    tester,
  ) async {
    final clock = SleepTestClock();
    final service = await pumpButton(tester, clock);

    await tester.tap(find.byTooltip('Sleep timer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10 minutes'));
    await tester.pumpAndSettle();

    expect(service.state.mode, SleepMode.duration);
    expect(find.text('10:00'), findsOneWidget);
    expect(find.byTooltip('Sleep timer'), findsNothing);

    await advance(tester, clock, const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('9:59'), findsOneWidget);
    service.cancel();
  });

  testWidgets('narrow screens collapse the pill to an icon and minutes', (
    tester,
  ) async {
    final clock = SleepTestClock();
    // The pill compacts when its slot is under 100 dp: a 190 dp row leaves the
    // pill 94 dp between the two 48 dp icon buttons.
    final service = await pumpButton(tester, clock, size: const Size(190, 640));

    service.startDuration(const Duration(minutes: 12, seconds: 34));
    await tester.pump();

    expect(find.text('12m'), findsOneWidget);
    expect(find.text('12:34'), findsNothing);
    expect(tester.takeException(), isNull);
    service.cancel();
  });

  testWidgets('end of track shows its label and the sheet turns it off', (
    tester,
  ) async {
    final clock = SleepTestClock();
    final service = await pumpButton(tester, clock);

    service.startEndOfTrack();
    await tester.pump();
    expect(find.text('End of track'), findsOneWidget);

    await tester.tap(find.text('End of track'));
    await tester.pumpAndSettle();

    expect(find.text('Stops at end of track'), findsOneWidget);
    await tester.tap(find.text('Turn off timer'));
    await tester.pumpAndSettle();

    expect(service.state.mode, SleepMode.off);
    expect(find.byTooltip('Sleep timer'), findsOneWidget);
    expect(find.text('Sleep timer off'), findsOneWidget);
  });
}
