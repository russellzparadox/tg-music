import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/widgets/apple_list.dart';

import 'gesture_test_support.dart';

class _Playing extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final _playingFlag = NotifierProvider<_Playing, bool>(_Playing.new);

Widget _app({bool reduceMotion = false}) => ProviderScope(
  overrides: [
    playerStateProvider.overrideWith((ref) {
      final tracks = [makeTrack('1_1', title: 'One')];
      return PlayerSnapshot(
        queue: tracks,
        index: 0,
        playing: ref.watch(_playingFlag),
        duration: tracks[0].duration,
        nextTrack: null,
      );
    }),
  ],
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
      child: child!,
    ),
    home: const Scaffold(
      body: Center(child: AppleNowPlayingBars(color: Colors.white)),
    ),
  ),
);

/// Pumps one frame at a time. A single long pump runs only one frame, which
/// does not advance a ticker that started just before it.
Future<void> _run(WidgetTester tester, int ms) async {
  for (var elapsed = 0; elapsed < ms; elapsed += 16) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void _setPlaying(WidgetTester tester, bool playing) {
  ProviderScope.containerOf(tester.element(find.byType(AppleNowPlayingBars)))
      .read(_playingFlag.notifier)
      .set(playing);
}

List<double> _heights(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(AppleNowPlayingBars),
      matching: find.byType(CustomPaint),
    ),
  );
  return (paint.painter! as NowPlayingBarsPainter).heights;
}

void _expectFlat(List<double> heights) {
  expect(heights, hasLength(NowPlayingBarsPainter.barCount));
  for (final h in heights) {
    expect(h, closeTo(NowPlayingBarsPainter.flatFraction, 1e-9));
  }
}

void main() {
  testWidgets('paused: bars are flat and equal, and no frames after settling', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await _run(tester, 300);
    _expectFlat(_heights(tester));
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Play, then pause: the bars ease down and the ticker stops.
    _setPlaying(tester, true);
    await _run(tester, 500);
    _setPlaying(tester, false);
    await _run(tester, 300);
    _expectFlat(_heights(tester));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('playing: bar heights change over time', (tester) async {
    await tester.pumpWidget(_app());
    _setPlaying(tester, true);
    await tester.pump();
    final before = _heights(tester);
    await _run(tester, 150);
    final after = _heights(tester);
    expect(after, isNot(equals(before)));
    // The bars are not all the same height while animating.
    expect(after.toSet().length, greaterThan(1));
  });

  testWidgets('resume eases back into the animation', (tester) async {
    await tester.pumpWidget(_app());
    _setPlaying(tester, false);
    await _run(tester, 300);
    _expectFlat(_heights(tester));

    _setPlaying(tester, true);
    await _run(tester, 150);
    expect(_heights(tester).toSet().length, greaterThan(1));
  });

  testWidgets('reduced motion: pause flattens instantly and nothing animates', (
    tester,
  ) async {
    await tester.pumpWidget(_app(reduceMotion: true));
    _setPlaying(tester, false);
    await tester.pump();
    _expectFlat(_heights(tester));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
