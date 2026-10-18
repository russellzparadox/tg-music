import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sleep_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/apple_style.dart';
import 'package:tg_music/ui/widgets/cover_art.dart';
import 'package:tg_music/ui/widgets/cover_shape_clip.dart';
import 'package:tg_music/ui/widgets/glass/liquid_glass.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';
import 'package:tg_music/ui/widgets/swipe_previews.dart';
import 'package:tg_music/ui/widgets/track_swipe.dart';

import 'gesture_test_support.dart';

final _queue = [
  makeTrack('0_1', title: 'Song Zero'),
  makeTrack('1_2', title: 'Song One'),
  makeTrack('2_3', title: 'Song Two'),
];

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

Future<_MovingPlayer> _pumpMini(
  WidgetTester tester, {
  ThemeData? theme,
  TextDirection direction = TextDirection.ltr,
}) async {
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
        trackByIdProvider.overrideWith((ref, id) async => _queue[1]),
        sleepTimerStateProvider.overrideWith(
          (ref) => Stream.value(const SleepTimerState.off()),
        ),
      ],
      child: Builder(
        builder: (context) {
          container = ProviderScope.containerOf(context);
          return MaterialApp(
            theme: theme ?? AppTheme.buildApple(Brightness.dark),
            builder: (context, child) =>
                Directionality(textDirection: direction, child: child!),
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

void main() {
  testWidgets(
    'Apple mini player: neighbours are rounded rects, never expressive',
    (tester) async {
      await _pumpMini(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Song One')),
      );
      await gesture.moveBy(const Offset(-60, 0));
      await gesture.moveBy(const Offset(-80, 0));
      await tester.pump();

      expect(find.byType(MiniPlayerNeighbor), findsOneWidget);
      expect(find.byType(CoverShapeClip), findsNothing);
      final cover = tester.widget<CoverArt>(
        find.descendant(
          of: find.byType(MiniPlayerNeighbor),
          matching: find.byType(CoverArt),
        ),
      );
      expect(cover.radius, AppleTokens.artRadius);
      expect(cover.size, 48);
      // No tonal Material card around it: same text styles as the live row.
      final live = tester.widget<Text>(find.text('Song One'));
      final peek = tester.widget<Text>(find.text('Song Two'));
      expect(peek.style, live.style);

      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets('Apple mini player: the glass pill stays put, content moves', (
    tester,
  ) async {
    await _pumpMini(tester);
    final pill = find.byType(LiquidGlass);
    final restPill = tester.getTopLeft(pill);
    final restCover = tester.getTopLeft(find.byType(CoverArt).first);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    await gesture.moveBy(const Offset(-40, 0));
    await gesture.moveBy(const Offset(-60, 0));
    await tester.pump();

    expect(tester.getTopLeft(pill), restPill);
    expect(
      tester.getTopLeft(find.byType(CoverArt).first).dx,
      lessThan(restCover.dx - 50),
    );

    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets(
    'Apple mini player: a completed swipe slides once and skips once',
    (tester) async {
      final player = await _pumpMini(tester);
      final restX = tester.getTopLeft(find.text('Song One')).dx;
      final width = tester.getSize(find.byType(MiniPlayer)).width;

      await tester.fling(find.text('Song One'), Offset(-width * 0.6, 0), 1500);
      // Run frame by frame until the track has changed.
      for (var i = 0; i < 60 && player.nexts == 0; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(player.nexts, 1);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // The new song sits at rest at once: no second slide or jump back.
      expect(find.text('Song One'), findsNothing);
      expect(find.text('Song Two'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Song Two')).dx, closeTo(restX, 0.5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getTopLeft(find.text('Song Two')).dx, closeTo(restX, 0.5));
      expect(player.nexts, 1);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets('Apple mini player: swiping right goes to the previous track', (
    tester,
  ) async {
    final player = await _pumpMini(tester);
    final width = tester.getSize(find.byType(MiniPlayer)).width;
    await tester.fling(find.text('Song One'), Offset(width * 0.6, 0), 1500);
    await tester.pumpAndSettle();
    expect(player.previouses, 1);
    expect(player.nexts, 0);
    expect(find.text('Song Zero'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('Apple mini player: a cancelled swipe springs back', (
    tester,
  ) async {
    final player = await _pumpMini(tester);
    final restX = tester.getTopLeft(find.text('Song One')).dx;

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    await gesture.moveBy(const Offset(-30, 0));
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.text('Song One')).dx, lessThan(restX - 20));
    await tester.pump(const Duration(milliseconds: 200)); // slow release
    await gesture.up();
    await tester.pumpAndSettle();

    expect(player.nexts, 0);
    expect(player.previewCommits, 0);
    expect(tester.getTopLeft(find.text('Song One')).dx, closeTo(restX, 0.5));
    expect(find.byType(MiniPlayerNeighbor), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('right-to-left mirrors the pager: swipe right = next', (
    tester,
  ) async {
    final player = await _pumpMini(tester, direction: TextDirection.rtl);
    final width = tester.getSize(find.byType(MiniPlayer)).width;
    await tester.fling(find.text('Song One'), Offset(width * 0.6, 0), 1500);
    await tester.pumpAndSettle();
    expect(player.nexts, 1);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('Material mini player keeps the expressive cover on neighbours', (
    tester,
  ) async {
    await _pumpMini(
      tester,
      theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    await gesture.moveBy(const Offset(-60, 0));
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(MiniPlayerNeighbor),
        matching: find.byType(CoverShapeClip),
      ),
      findsOneWidget,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('Apple artwork neighbour: rounded rect with shadow, no shape', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildApple(Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: ArtworkNeighbor(track: _queue[2]),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(CoverShapeClip), findsNothing);
    expect(find.byType(AppleArtworkFrame), findsOneWidget);
    final clip = tester.widget<ClipRRect>(
      find
          .descendant(
            of: find.byType(AppleArtworkFrame),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    expect(
      clip.borderRadius,
      BorderRadius.circular(AppleTokens.largeArtRadius),
    );
    final deco = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(AppleArtworkFrame),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect((deco.decoration as BoxDecoration).boxShadow, isNotEmpty);
  });

  testWidgets('TrackSwipe pinned mode keeps the frame still', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            child: TrackSwipe(
              nextPreview: const Text('next'),
              pinnedBuilder: (context, stage) => Container(
                key: const Key('frame'),
                height: 60,
                color: Colors.red,
                child: stage(const Text('now')),
              ),
            ),
          ),
        ),
      ),
    );
    final rest = tester.getTopLeft(find.byKey(const Key('frame')));
    final g = await tester.startGesture(tester.getCenter(find.text('now')));
    await g.moveBy(const Offset(-40, 0));
    await g.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(const Key('frame'))), rest);
    expect(find.text('next'), findsOneWidget);
    await g.up();
    await tester.pumpAndSettle();
  });

  group('Material mini player swipe', () {
    final material = AppTheme.build(AppTheme.fallbackScheme(Brightness.light));

    testWidgets('the card stays put, content slides, neighbour matches', (
      tester,
    ) async {
      await _pumpMini(tester, theme: material);
      final card = find.byType(LinearProgressIndicator);
      final restCard = tester.getTopLeft(card);
      final restCover = tester.getTopLeft(find.byType(CoverArt).first);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Song One')),
      );
      await gesture.moveBy(const Offset(-40, 0));
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      expect(tester.getTopLeft(card), restCard);
      expect(
        tester.getTopLeft(find.byType(CoverArt).first).dx,
        lessThan(restCover.dx - 50),
      );
      final neighbour = tester.widget<CoverArt>(
        find.descendant(
          of: find.byType(MiniPlayerNeighbor),
          matching: find.byType(CoverArt),
        ),
      );
      expect(
        neighbour.size,
        tester.widget<CoverArt>(find.byType(CoverArt).first).size,
      );
      final live = tester.widget<Text>(find.text('Song One'));
      final peek = tester.widget<Text>(find.text('Song Two'));
      expect(peek.style, live.style);
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('a completed swipe slides once and skips once', (tester) async {
      final player = await _pumpMini(tester, theme: material);
      final restX = tester.getTopLeft(find.text('Song One')).dx;
      final width = tester.getSize(find.byType(MiniPlayer)).width;
      await tester.fling(find.text('Song One'), Offset(-width * 0.6, 0), 1500);
      for (var i = 0; i < 60 && player.nexts == 0; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(player.nexts, 1);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.text('Song One'), findsNothing);
      expect(tester.getTopLeft(find.text('Song Two')).dx, closeTo(restX, 0.5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getTopLeft(find.text('Song Two')).dx, closeTo(restX, 0.5));
      expect(player.nexts, 1);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('swipe right goes back; cancel springs back; RTL mirrors', (
      tester,
    ) async {
      var player = await _pumpMini(tester, theme: material);
      final restX = tester.getTopLeft(find.text('Song One')).dx;
      final width = tester.getSize(find.byType(MiniPlayer)).width;
      final g = await tester.startGesture(
        tester.getCenter(find.text('Song One')),
      );
      await g.moveBy(const Offset(-30, 0));
      await g.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 200));
      await g.up();
      await tester.pumpAndSettle();
      expect(player.nexts, 0);
      expect(tester.getTopLeft(find.text('Song One')).dx, closeTo(restX, 0.5));
      expect(find.byType(MiniPlayerNeighbor), findsNothing);

      await tester.fling(find.text('Song One'), Offset(width * 0.6, 0), 1500);
      await tester.pumpAndSettle();
      expect(player.previouses, 1);
      expect(find.text('Song Zero'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));

      await tester.pumpWidget(const SizedBox());
      player = await _pumpMini(
        tester,
        theme: material,
        direction: TextDirection.rtl,
      );
      await tester.fling(find.text('Song One'), Offset(width * 0.6, 0), 1500);
      await tester.pumpAndSettle();
      expect(player.nexts, 1);
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}
