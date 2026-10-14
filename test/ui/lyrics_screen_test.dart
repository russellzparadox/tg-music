import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/lyrics/lrc_parser.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../lyrics/lyrics_fixtures.dart';

/// Player stand-in: the screen only reads snapshots and calls seek.
class _FakePlayer extends Fake implements PlayerService {
  _FakePlayer(this._controller);

  final StreamController<PlayerSnapshot> _controller;
  PlayerSnapshot snap = const PlayerSnapshot();
  Duration? seeked;

  @override
  PlayerSnapshot get snapshot => snap;

  @override
  Stream<PlayerSnapshot> get snapshots => _controller.stream;

  @override
  Future<void> seek(Duration position) async => seeked = position;
}

final _track = lyricsTrack();
final _other = lyricsTrack(messageId: 9, title: 'Other');

Lyrics _synced() => Lyrics(
      source: 'lrclib',
      lines: parseLrc(
        '[00:01.00]first\n[00:02.00]second\n[00:04.00]third\n',
      ),
    );

class _Harness {
  _Harness(WidgetTester tester) : _tester = tester {
    _controller = StreamController<PlayerSnapshot>.broadcast();
    player = _FakePlayer(_controller);
  }

  final WidgetTester _tester;
  late final StreamController<PlayerSnapshot> _controller;
  late final _FakePlayer player;
  final List<LyricsRequest> requests = [];

  Future<void> pump({
    required Future<Lyrics?> Function(LyricsRequest req) lookup,
  }) async {
    _tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    _tester.view.devicePixelRatio = 3;
    addTearDown(_tester.view.reset);
    addTearDown(_controller.close);

    await _tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerServiceProvider.overrideWithValue(player),
          playerSnapshotProvider.overrideWith((ref) => _controller.stream),
          lyricsProvider.overrideWith((ref, req) {
            requests.add(req);
            return lookup(req);
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: LyricsScreen(track: _track),
        ),
      ),
    );
    await _tester.pump();
    await _tester.pump();
  }

  /// Pushes a player state and lets the screen rebuild.
  Future<void> emit({Track? current, Duration position = Duration.zero}) async {
    final snap = PlayerSnapshot(
      queue: current == null ? const [] : [current],
      index: current == null ? null : 0,
      playing: current != null,
      position: position,
      duration: const Duration(minutes: 3),
    );
    player.snap = snap;
    _controller.add(snap);
    await _tester.pump();
    await _tester.pump(const Duration(milliseconds: 400));
  }

  FontWeight? weightOf(String text) {
    final style = _tester.widget<AnimatedDefaultTextStyle>(
      find
          .ancestor(
            of: find.text(text),
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .first,
    );
    return style.style.fontWeight;
  }
}

void main() {
  testWidgets('the active line is bold and follows the position',
      (tester) async {
    final h = _Harness(tester);
    await h.pump(lookup: (_) async => _synced());
    await h.emit(current: _track, position: const Duration(milliseconds: 2100));

    expect(h.weightOf('second'), FontWeight.w700);
    expect(h.weightOf('first'), FontWeight.w600);

    await h.emit(current: _track, position: const Duration(milliseconds: 4500));

    expect(h.weightOf('third'), FontWeight.w700);
    expect(h.weightOf('second'), FontWeight.w600);
  });

  testWidgets('tapping a line seeks the playing track to that line',
      (tester) async {
    final h = _Harness(tester);
    await h.pump(lookup: (_) async => _synced());
    await h.emit(current: _track);

    await tester.tap(find.text('second'));
    await tester.pump();

    expect(h.player.seeked, const Duration(seconds: 2));
  });

  testWidgets('tapping a line does not seek when another track is playing',
      (tester) async {
    final h = _Harness(tester);
    // Another track is already playing when the screen opens for _track.
    h.player.snap = PlayerSnapshot(queue: [_other], index: 0, playing: true);
    await h.pump(lookup: (_) async => _synced());
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('second'), findsOneWidget);
    await tester.tap(find.text('second'));
    await tester.pump();

    expect(h.player.seeked, isNull);
  });

  testWidgets('plain lyrics render with a Not synced caption', (tester) async {
    final h = _Harness(tester);
    await h.pump(
      lookup: (_) async => const Lyrics(source: 'embedded', plain: 'Hello\nworld'),
    );

    expect(find.text('Not synced'), findsOneWidget);
    expect(find.textContaining('Hello'), findsOneWidget);
  });

  testWidgets('instrumental shows Instrumental', (tester) async {
    final h = _Harness(tester);
    await h.pump(
      lookup: (_) async =>
          const Lyrics(source: 'lrclib', instrumental: true),
    );

    expect(find.text('Instrumental'), findsOneWidget);
  });

  testWidgets('not found offers Try again, which bypasses the cache',
      (tester) async {
    final h = _Harness(tester);
    await h.pump(
      lookup: (req) async => req.forceRefresh ? _synced() : null,
    );

    expect(find.text('No lyrics found'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(h.requests.last.forceRefresh, isTrue);
    expect(find.text('No lyrics found'), findsNothing);
    expect(find.text('second'), findsOneWidget);
  });

  testWidgets('offline shows an error with Retry that loads again',
      (tester) async {
    final h = _Harness(tester);
    var calls = 0;
    await h.pump(lookup: (_) async {
      calls++;
      if (calls == 1) throw const LyricsUnavailableException('offline');
      return _synced();
    });

    expect(find.textContaining("Couldn't reach LRCLIB"), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();

    expect(calls, 2);
    expect(find.text('second'), findsOneWidget);
  });
}
