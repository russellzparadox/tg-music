import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/sleep_providers.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/cover_art.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';
import 'package:tg_music/ui/widgets/track_swipe.dart';

import 'gesture_test_support.dart';

final _queue = [
  makeTrack('0_1', title: 'Song Zero'),
  makeTrack('1_2', title: 'Song One'),
  makeTrack('2_3', title: 'Song Two'),
];

const _frame = Duration(milliseconds: 16);

class _Index extends Notifier<int> {
  @override
  int build() => 1;
  void set(int v) => state = v;
}

final _indexProvider = NotifierProvider<_Index, int>(_Index.new);

/// A player whose next / previous really move the queue index.
class _MovingPlayer extends FakePlayer {
  _MovingPlayer(this.setIndex);
  final void Function(int Function(int)) setIndex;

  @override
  Future<void> next() async {
    nexts++;
    setIndex((i) => i + 1);
  }

  @override
  Future<void> skipToPrevious() async {
    previouses++;
    setIndex((i) => i - 1);
  }
}

PlayerSnapshot _snap(int i) => PlayerSnapshot(
  queue: _queue,
  index: i,
  duration: _queue[i].duration,
  nextTrack: i + 1 < _queue.length ? _queue[i + 1] : null,
  previousTrack: i > 0 ? _queue[i - 1] : null,
);

Future<_MovingPlayer> _pumpPlayer(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  late ProviderContainer container;
  final player = _MovingPlayer(
    (f) => container
        .read(_indexProvider.notifier)
        .set(f(container.read(_indexProvider))),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerServiceProvider.overrideWithValue(player),
        playerStateProvider.overrideWith(
          (ref) => _snap(ref.watch(_indexProvider)),
        ),
        trackByIdProvider.overrideWith(
          (ref, id) async => _queue.firstWhere((t) => t.id == id),
        ),
        sleepTimerStateProvider.overrideWith(
          (ref) => Stream.value(const SleepTimerState.off()),
        ),
      ],
      child: Builder(
        builder: (context) {
          container = ProviderScope.containerOf(context);
          return MaterialApp(
            theme: AppTheme.buildApple(Brightness.dark),
            home: const NowPlayingScreen(),
          );
        },
      ),
    ),
  );
  await tester.pump();
  return player;
}

Finder _art(String trackId) =>
    find.byWidgetPredicate((w) => w is CoverArt && w.trackId == trackId);

void main() {
  _miniGroup();
  testWidgets('f) after a swipe the title changes at once, not in 380 ms', (
    tester,
  ) async {
    final player = await _pumpPlayer(tester);
    final width = tester.getSize(find.byType(TrackSwipe)).width;
    await tester.fling(find.byType(TrackSwipe), Offset(-width * 0.6, 0), 1500);
    for (var i = 0; i < 60 && player.nexts == 0; i++) {
      await tester.pump(_frame);
    }
    expect(player.nexts, 1);
    // Frames until the old title has left the screen.
    var frames = 0;
    while (find.text('Song One').evaluate().isNotEmpty && frames < 60) {
      await tester.pump(_frame);
      frames++;
    }
    expect(frames * 16, lessThanOrEqualTo(120 + 16));
    await tester.pumpAndSettle();
  });

  testWidgets('f) the art is moved once, by the swipe, not again on the swap', (
    tester,
  ) async {
    final player = await _pumpPlayer(tester);
    final centreX = tester.getCenter(find.byType(TrackSwipe)).dx;
    final width = tester.getSize(find.byType(TrackSwipe)).width;
    await tester.fling(find.byType(TrackSwipe), Offset(-width * 0.6, 0), 1500);
    final xs = <double>[];
    for (var i = 0; i < 60 && player.nexts == 0; i++) {
      await tester.pump(_frame);
      if (_art('2_3').evaluate().isNotEmpty) {
        xs.add(tester.getCenter(_art('2_3')).dx);
      }
    }
    expect(player.nexts, 1);
    // After the swap the new art must sit still at the centre.
    final afterSwap = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(_frame);
      afterSwap.add(tester.getCenter(_art('2_3')).dx);
    }
    for (final x in afterSwap) {
      expect(x, closeTo(centreX, 1.5));
    }
    expect(xs, isNotEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('g) drag down past the start and back up: stays, no queue', (
    tester,
  ) async {
    await _pumpPlayer(tester);
    final titleY = tester.getTopLeft(find.text('Song One')).dy;
    final g = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, 20));
      await tester.pump(_frame);
    }
    for (var i = 0; i < 12; i++) {
      await g.moveBy(const Offset(0, -15));
      await tester.pump(_frame);
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(find.byType(QueueSheet), findsNothing);
    expect(tester.getTopLeft(find.text('Song One')).dy, closeTo(titleY, 0.5));
  });
}

Future<_MovingPlayer> _pumpMini(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  late ProviderContainer container;
  final player = _MovingPlayer(
    (f) => container
        .read(_indexProvider.notifier)
        .set(f(container.read(_indexProvider))),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerServiceProvider.overrideWithValue(player),
        playerStateProvider.overrideWith(
          (ref) => _snap(ref.watch(_indexProvider)),
        ),
        trackByIdProvider.overrideWith(
          (ref, id) async => _queue.firstWhere((t) => t.id == id),
        ),
        sleepTimerStateProvider.overrideWith(
          (ref) => Stream.value(const SleepTimerState.off()),
        ),
      ],
      child: Builder(
        builder: (context) {
          container = ProviderScope.containerOf(context);
          return MaterialApp(
            theme: AppTheme.buildApple(Brightness.dark),
            home: const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: MiniPlayer(),
              ),
            ),
          );
        },
      ),
    ),
  );
  await tester.pump();
  return player;
}

void _miniGroup() {
  testWidgets('h) mini swipe up follows the finger frame by frame and opens', (
    tester,
  ) async {
    await _pumpMini(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    final tops = <double>[];
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(0, -30));
      await tester.pump(_frame);
      if (find.byType(NowPlayingScreen).evaluate().isNotEmpty) {
        tops.add(tester.getTopLeft(find.byType(NowPlayingScreen)).dy);
      }
    }
    // The page rises with the finger: never jumps, never sinks back.
    expect(tops.length, greaterThan(3));
    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], lessThanOrEqualTo(tops[i - 1] + 0.5));
      expect(tops[i - 1] - tops[i], lessThan(800 / 4));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
  });

  testWidgets('h) mini swipe down opens nothing', (tester) async {
    await _pumpMini(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(0, 30));
      await tester.pump(_frame);
      expect(find.byType(NowPlayingScreen), findsNothing);
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);
  });
}
