import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sleep_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/track_swipe.dart';

import 'gesture_test_support.dart';

/// Song Two is 4 minutes, so the times show whether they came from it.
final _queue = [
  makeTrack('0_1', title: 'Song Zero'),
  makeTrack('1_2', title: 'Song One'),
  makeTrack(
    '2_3',
    title: 'Song Two',
  ).copyWith(duration: const Duration(minutes: 4)),
];

const _frame = Duration(milliseconds: 16);

class _Index extends Notifier<int> {
  @override
  int build() => 1;
  void set(int v) => state = v;
}

final _indexProvider = NotifierProvider<_Index, int>(_Index.new);

/// Skips are recorded but the queue index only moves when the test moves it,
/// so the player snapshot can be held back for as long as a test needs.
class _LaggingPlayer extends FakePlayer {}

PlayerSnapshot _snap(int i) => PlayerSnapshot(
  queue: _queue,
  index: i,
  duration: _queue[i].duration,
  position: const Duration(seconds: 42),
  nextTrack: i + 1 < _queue.length ? _queue[i + 1] : null,
  previousTrack: i > 0 ? _queue[i - 1] : null,
);

class _Harness {
  _Harness(this.player, this.container);
  final _LaggingPlayer player;
  final ProviderContainer container;

  /// Lets the snapshot catch up to queue index [i].
  void snapshotAt(int i) => container.read(_indexProvider.notifier).set(i);
}

Future<_Harness> _pumpNowPlaying(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  late ProviderContainer container;
  final player = _LaggingPlayer();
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
  return _Harness(player, container);
}

/// Flings the artwork and pumps until the swipe has committed.
Future<void> _commitSwipe(
  WidgetTester tester,
  _LaggingPlayer player, {
  required bool forward,
}) async {
  final width = tester.getSize(find.byType(TrackSwipe)).width;
  final dx = forward ? -width * 0.6 : width * 0.6;
  await tester.fling(find.byType(TrackSwipe), Offset(dx, 0), 1500);
  for (var i = 0; i < 60 && player.previewCommits == 0; i++) {
    await tester.pump(_frame);
  }
  expect(player.previewCommits, 1);
}

void main() {
  testWidgets(
    'A) the title, artist and times show the neighbour on the frame after commit, while the snapshot lags 30 frames',
    (tester) async {
      final h = await _pumpNowPlaying(tester);
      expect(find.text('Song One'), findsOneWidget);
      await _commitSwipe(tester, h.player, forward: true);
      // The snapshot has not moved: it still says Song One.
      expect(h.player.nexts, 0);

      await tester.pump(_frame);
      expect(find.text('Song Two'), findsWidgets);
      expect(find.text('Fake Artist'), findsWidgets);
      // The times reset to 0:00 of the neighbour's 4 minutes.
      expect(find.text('0:00'), findsWidgets);
      expect(find.text('-4:00'), findsWidgets);
      expect(find.text('-3:00'), findsNothing);

      // Thirty frames with the snapshot still behind: the new song stays.
      for (var i = 0; i < 30; i++) {
        await tester.pump(_frame);
        await tester.pump(_frame);
        if (i > 8) {
          expect(find.text('Song One'), findsNothing);
        }
      }
      expect(find.text('Song Two'), findsWidgets);

      // The snapshot catches up: the same song, no change on screen.
      h.snapshotAt(2);
      await tester.pump(_frame);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Song Two'), findsWidgets);
      expect(find.text('Song One'), findsNothing);
      // The snapshot's own position (0:42) of the 4-minute song now counts.
      expect(find.text('-3:18'), findsWidgets);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('A) a swipe back shows the previous song at once too', (
    tester,
  ) async {
    final h = await _pumpNowPlaying(tester);
    await _commitSwipe(tester, h.player, forward: false);
    await tester.pump(_frame);
    expect(find.text('Song Zero'), findsWidgets);
    // The old title finishes its 100 ms fade.
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Song One'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'A) the pending song gives up after about 2 s if the snapshot never arrives',
    (tester) async {
      final h = await _pumpNowPlaying(tester);
      await _commitSwipe(tester, h.player, forward: true);
      await tester.pump(_frame);
      expect(find.text('Song Two'), findsWidgets);
      // Long past the 2 s safety timeout, with the snapshot still on Song One.
      for (var i = 0; i < 160; i++) {
        await tester.pump(_frame);
      }
      expect(find.text('Song One'), findsWidgets);
      expect(find.text('Song Two'), findsNothing);
      await tester.pumpAndSettle();
    },
  );
}
