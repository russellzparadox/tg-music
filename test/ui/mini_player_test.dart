import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';

final _track = Track(
  id: '1_2',
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-1',
  title: 'Fake Song',
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'fake.mp3',
  dateAdded: DateTime(2024),
);

class _FakePlayer extends Fake implements PlayerService {
  int nexts = 0;
  int previouses = 0;

  @override
  Future<void> next() async => nexts++;

  @override
  Future<void> previous() async => previouses++;

  @override
  Future<void> togglePlay() async {}
}

Future<_FakePlayer> _pump(WidgetTester tester) async {
  final player = _FakePlayer();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerServiceProvider.overrideWithValue(player),
        playerStateProvider.overrideWithValue(
          PlayerSnapshot(queue: [_track], index: 0, duration: _track.duration),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: const Scaffold(
          body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()),
        ),
      ),
    ),
  );
  await tester.pump();
  return player;
}

void main() {
  testWidgets('swipe left skips to next track', (tester) async {
    final player = await _pump(tester);
    final width = tester.getSize(find.byType(MiniPlayer)).width;

    await tester.fling(find.text('Fake Song'), Offset(-width * 0.6, 0), 1200);
    await tester.pumpAndSettle();

    expect(player.nexts, 1);
    expect(player.previouses, 0);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('swipe right goes to previous track', (tester) async {
    final player = await _pump(tester);
    final width = tester.getSize(find.byType(MiniPlayer)).width;

    await tester.fling(find.text('Fake Song'), Offset(width * 0.6, 0), 1200);
    await tester.pumpAndSettle();

    expect(player.previouses, 1);
    expect(player.nexts, 0);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('short slow drag springs back without skipping', (tester) async {
    final player = await _pump(tester);
    final card = find.byType(InkWell).first;
    final restX = tester.getTopLeft(card).dx;

    await tester.drag(find.text('Fake Song'), const Offset(-40, 0));
    await tester.pumpAndSettle();

    expect(player.nexts, 0);
    expect(player.previouses, 0);
    expect(tester.getTopLeft(card).dx, closeTo(restX, 0.5));
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('next button still works and does not count as a swipe', (
    tester,
  ) async {
    final player = await _pump(tester);

    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await tester.pumpAndSettle();

    expect(player.nexts, 1);
    expect(player.previouses, 0);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });
}
