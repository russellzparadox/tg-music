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
import 'package:tg_music/ui/widgets/cover_art.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';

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

PlayerSnapshot _snap(int i) => PlayerSnapshot(
  queue: _queue,
  index: i,
  duration: _queue[i].duration,
  nextTrack: i + 1 < _queue.length ? _queue[i + 1] : null,
  previousTrack: i > 0 ? _queue[i - 1] : null,
);

/// Skips are recorded; the snapshot never moves on its own, so the content
/// stays in its committed place for as long as a test looks at it.
class _HeldPlayer extends FakePlayer {}

Future<_HeldPlayer> _pumpMini(
  WidgetTester tester, {
  required ThemeData theme,
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final player = _HeldPlayer();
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
      child: MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()),
        ),
      ),
    ),
  );
  await tester.pump();
  return player;
}

/// The clip of the stage that holds the moving content: the smallest ClipRect
/// around the live title. Read at rest, before the content leaves it.
Rect _stageClip(WidgetTester tester) {
  final titleCentre = tester.getCenter(find.text('Song One'));
  Rect? best;
  for (final e
      in find
          .ancestor(of: find.text('Song One'), matching: find.byType(ClipRect))
          .evaluate()) {
    final r = tester.getRect(find.byWidget(e.widget));
    if (!r.contains(titleCentre)) continue;
    if (best == null || r.width * r.height < best.width * best.height) {
      best = r;
    }
  }
  expect(best, isNotNull, reason: 'no clip around the mini title');
  return best!;
}

/// Rects of the outgoing content (its cover and its title).
List<Rect> _outgoing(WidgetTester tester) => [
  for (final e
      in find
          .byWidgetPredicate((w) => w is CoverArt && w.trackId == '1_2')
          .evaluate())
    tester.getRect(find.byWidget(e.widget)),
  for (final e in find.text('Song One').evaluate())
    tester.getRect(find.byWidget(e.widget)),
];

void _expectOutsideClip(Rect clip, List<Rect> parts) {
  for (final r in parts) {
    final overlap = clip.intersect(r);
    expect(
      overlap.width <= 0.01 || overlap.height <= 0.01,
      isTrue,
      reason: 'outgoing content $r overlaps the clip $clip',
    );
  }
}

void main() {
  final apple = AppTheme.buildApple(Brightness.dark);
  final material = AppTheme.build(AppTheme.fallbackScheme(Brightness.light));

  for (final entry in {
    'Apple pill': apple,
    'Material card': material,
  }.entries) {
    group('${entry.key}: a committed skip', () {
      testWidgets('forward: the outgoing content ends fully outside the stage', (
        tester,
      ) async {
        final player = await _pumpMini(tester, theme: entry.value);
        final width = tester.getSize(find.byType(MiniPlayer)).width;
        final clip = _stageClip(tester);
        await tester.fling(
          find.text('Song One'),
          Offset(-width * 0.6, 0),
          1500,
        );
        for (var i = 0; i < 60 && player.nexts == 0; i++) {
          await tester.pump(_frame);
        }
        expect(player.nexts, 1);
        // The slide has landed; the held snapshot keeps the neighbour centred.
        for (var i = 0; i < 20; i++) {
          await tester.pump(_frame);
          _expectOutsideClip(clip, _outgoing(tester));
        }
        expect(find.text('Song Two'), findsOneWidget);
        await tester.pumpAndSettle();
      });

      testWidgets('back: the outgoing content ends fully outside the stage', (
        tester,
      ) async {
        final player = await _pumpMini(tester, theme: entry.value);
        final width = tester.getSize(find.byType(MiniPlayer)).width;
        final clip = _stageClip(tester);
        await tester.fling(find.text('Song One'), Offset(width * 0.6, 0), 1500);
        for (var i = 0; i < 60 && player.previouses == 0; i++) {
          await tester.pump(_frame);
        }
        expect(player.previouses, 1);
        for (var i = 0; i < 20; i++) {
          await tester.pump(_frame);
          _expectOutsideClip(clip, _outgoing(tester));
        }
        expect(find.text('Song Zero'), findsOneWidget);
        await tester.pumpAndSettle();
      });
    });
  }

  testWidgets('C) the mini cover is in place on every frame of the close', (
    tester,
  ) async {
    await _pumpMini(tester, theme: apple);
    // Open Now Playing from the pill, then close it.
    await tester.tap(find.text('Song One'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    final miniCover = find.descendant(
      of: find.byType(MiniPlayer),
      matching: find.byType(CoverArt),
    );
    Navigator.of(tester.element(find.byType(NowPlayingScreen))).pop();
    for (var i = 0; i < 40; i++) {
      await tester.pump(_frame);
      expect(miniCover, findsOneWidget, reason: 'frame $i has no cover');
      final size = tester.getSize(miniCover);
      expect(size.width, greaterThan(0), reason: 'frame $i cover collapsed');
    }
    await tester.pumpAndSettle();
  });
}
