import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/lyrics_dao.dart';
import 'package:tg_music/lyrics/lrc_parser.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/player/apple_player.dart';
import 'package:tg_music/ui/widgets/wavy_seek_bar.dart';

import '../lyrics/lyrics_fixtures.dart';

/// Player stand-in: the screen only reads snapshots and calls seek.
class _FakePlayer extends Fake implements PlayerService {
  _FakePlayer(this._controller);

  final StreamController<PlayerSnapshot> _controller;
  PlayerSnapshot snap = const PlayerSnapshot();
  Duration? seeked;
  int toggles = 0;
  int nexts = 0;
  int previouses = 0;
  final List<List<Track>> played = [];

  @override
  PlayerSnapshot get snapshot => snap;

  @override
  Stream<PlayerSnapshot> get snapshots => _controller.stream;

  @override
  Future<void> seek(Duration position) async => seeked = position;

  @override
  Future<void> togglePlay() async => toggles++;

  @override
  Future<void> next() async => nexts++;

  @override
  Future<void> previous({bool restartIfPlayed = true}) async => previouses++;

  @override
  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async =>
      played.add(tracks);
}

/// In-memory offsets; the screen only reads and writes the offset.
class _FakeDao extends Fake implements LyricsDao {
  final Map<String, int> offsets = {};

  @override
  Future<int> offsetMs(String trackId) async => offsets[trackId] ?? 0;

  @override
  Future<void> setOffsetMs(String trackId, int ms) async =>
      offsets[trackId] = ms.clamp(-30000, 30000);
}

final _track = lyricsTrack();
final _other = lyricsTrack(messageId: 9, title: 'Other');

Lyrics _synced() => Lyrics(
  source: 'lrclib',
  lines: parseLrc('[00:01.00]first\n[00:02.00]second\n[00:04.00]third\n'),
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
  final dao = _FakeDao();

  Future<void> pump({
    required Future<Lyrics?> Function(LyricsRequest req) lookup,
    double textScale = 1.0,
    ThemeData? theme,
    Widget? home,
    Lyrics? stored,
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
          lyricsDaoProvider.overrideWithValue(dao),
          // What the database holds for the track (no network).
          lyricsLocalProvider.overrideWith((ref, _) async => stored),
          lyricsProvider.overrideWith((ref, req) {
            requests.add(req);
            return lookup(req);
          }),
        ],
        child: MaterialApp(
          theme:
              theme ??
              AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home ?? LyricsScreen(track: _track),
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

  /// The text colour of a lyric line.
  Color? colorOf(String text) => _tester
      .widget<AnimatedDefaultTextStyle>(
        find
            .ancestor(
              of: find.text(text),
              matching: find.byType(AnimatedDefaultTextStyle),
            )
            .first,
      )
      .style
      .color;

  /// Material: the active line is onSurface, the others dimmed.
  void expectLines(String active, List<String> others) {
    final cs = Theme.of(_tester.element(find.byType(LyricsScreen))).colorScheme;
    expect(colorOf(active), cs.onSurface);
    // Dimmed lines are a stronger ink on light so they stay 3:1 (PlayerInk).
    final dim = cs.onSurfaceVariant.withValues(
      alpha: cs.brightness == Brightness.light ? 0.68 : 0.5,
    );
    for (final o in others) {
      expect(colorOf(o), dim);
    }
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

/// 80 lines that each wrap to several rows, so heights are far from uniform.
Lyrics _long() => Lyrics(
  source: 'lrclib',
  lines: parseLrc(
    [
      for (var i = 0; i < 80; i++)
        '[${(i * 2 ~/ 60).toString().padLeft(2, '0')}:'
            '${(i * 2 % 60).toString().padLeft(2, '0')}.00]'
            'Line $i ${'word ' * (4 + (i % 5) * 4)}end$i',
    ].join('\n'),
  ),
);

/// Lets routes and sheets finish animating. The scrubber's wave never rests
/// while a song plays, so `pumpAndSettle` would time out.
Future<void> _settleUi(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

/// Lets a far scroll finish: each frame can only build what the last jump
/// brought into range, so a few frames are needed before the spring.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump(const Duration(seconds: 2));
}

/// Scrolls by hand, taps Jump and checks the active line lands near the
/// reading position, in both directions.
Future<void> _checkJump(
  WidgetTester tester,
  _Harness h, {
  required ThemeData theme,
  required double minFraction,
  required double maxFraction,
}) async {
  await h.pump(lookup: (_) async => _long(), theme: theme);
  // Line 40 is active at 80.5 s.
  await h.emit(current: _track, position: const Duration(milliseconds: 80500));
  await _settle(tester);
  final active = find.textContaining('Line 40 ');
  final viewport = tester.getSize(find.byType(ListView)).height;
  final top = tester.getTopLeft(find.byType(ListView)).dy;

  double fraction() => (tester.getCenter(active).dy - top) / viewport;

  expect(active, findsOneWidget);

  Future<void> jumpAndCheck() async {
    expect(find.text('Jump to current line'), findsOneWidget);
    await tester.tap(find.text('Jump to current line'));
    await tester.pump();
    await _settle(tester);
    expect(active, findsOneWidget);
    expect(fraction(), inInclusiveRange(minFraction, maxFraction));
    expect(find.text('Jump to current line'), findsNothing);
  }

  final position = tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position;

  // A small hand scroll pauses auto-follow; then move far away.
  Future<void> scrollAwayTo(double pixels) async {
    await tester.drag(find.byType(ListView), const Offset(0, -100));
    await tester.pump();
    position.jumpTo(pixels);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  // Far above the active line.
  await scrollAwayTo(position.minScrollExtent);
  expect(active, findsNothing);
  await jumpAndCheck();

  // Far below it.
  await scrollAwayTo(position.maxScrollExtent);
  expect(active, findsNothing);
  await jumpAndCheck();

  // Auto-follow resumed: the next line is followed without touching anything.
  await h.emit(current: _track, position: const Duration(milliseconds: 82500));
  await _settle(tester);
  final next = find.textContaining('Line 41 ');
  expect(
    (tester.getCenter(next).dy - top) / viewport,
    inInclusiveRange(minFraction, maxFraction),
  );
}

void main() {
  testWidgets('stored lyrics show while a lookup that needs the network runs', (
    tester,
  ) async {
    final h = _Harness(tester);
    final hanging = Completer<Lyrics?>();
    await h.pump(lookup: (_) => hanging.future, stored: _synced());

    expect(find.text('second'), findsOneWidget);
    expect(find.textContaining("Couldn't reach"), findsNothing);
  });

  testWidgets('every provider down: stored lyrics stay, no error panel', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(
      lookup: (_) async => throw const LyricsUnavailableException(
        'offline',
        tried: ['LRCLIB', 'NetEase', 'QQ Music', 'lyrics.ovh'],
      ),
      stored: _synced(),
    );

    expect(find.text('second'), findsOneWidget);
    expect(find.textContaining("Couldn't reach"), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('every provider down and nothing stored: the error is shown', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(
      lookup: (_) async => throw const LyricsUnavailableException(
        'offline',
        tried: ['LRCLIB'],
      ),
    );

    expect(find.textContaining("Couldn't reach LRCLIB"), findsOneWidget);
  });

  testWidgets('the active line is emphasised and follows the position', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(lookup: (_) async => _synced());
    await h.emit(current: _track, position: const Duration(milliseconds: 2100));

    h.expectLines('second', ['first', 'third']);
    expect(h.weightOf('second'), FontWeight.w800);
    expect(h.weightOf('first'), FontWeight.w800);

    await h.emit(current: _track, position: const Duration(milliseconds: 4500));

    h.expectLines('third', ['first', 'second']);
  });

  testWidgets('Jump to current line reaches a far line (Material)', (
    tester,
  ) async {
    await _checkJump(
      tester,
      _Harness(tester),
      theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      minFraction: 0.2,
      maxFraction: 0.5,
    );
  });

  testWidgets('Jump to current line reaches a far line (Apple)', (
    tester,
  ) async {
    await _checkJump(
      tester,
      _Harness(tester),
      theme: AppTheme.buildApple(Brightness.dark),
      minFraction: 0.2,
      maxFraction: 0.5,
    );
  });

  testWidgets('tapping a line seeks the playing track to that line', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(lookup: (_) async => _synced());
    await h.emit(current: _track);

    await tester.tap(find.text('second'));
    await tester.pump();

    expect(h.player.seeked, const Duration(seconds: 2));
  });

  testWidgets('tapping a line does not seek when another track is playing', (
    tester,
  ) async {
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
      lookup: (_) async =>
          const Lyrics(source: 'embedded', plain: 'Hello\nworld'),
    );

    expect(find.text('Not synced'), findsOneWidget);
    expect(find.textContaining('Hello'), findsOneWidget);
  });

  testWidgets('instrumental shows Instrumental', (tester) async {
    final h = _Harness(tester);
    await h.pump(
      lookup: (_) async => const Lyrics(source: 'lrclib', instrumental: true),
    );

    expect(find.text('Instrumental'), findsOneWidget);
  });

  testWidgets('not found offers Try again, which bypasses the cache', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(lookup: (req) async => req.forceRefresh ? _synced() : null);

    expect(find.text('No lyrics found'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(h.requests.last.forceRefresh, isTrue);
    expect(find.text('No lyrics found'), findsNothing);
    expect(find.text('second'), findsOneWidget);
  });

  group('offset and romanization', () {
    Lyrics fiveTenFifteen() => Lyrics(
      source: 'lrclib',
      lines: parseLrc('[00:05.00]one\n[00:10.00]two\n[00:15.00]سلام دوست\n'),
    );

    Future<void> openOptions(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Lyrics options'));
      await _settleUi(tester);
    }

    testWidgets('with no offset line 2 is active at 10.5 s', (tester) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => fiveTenFifteen());
      await h.emit(
        current: _track,
        position: const Duration(milliseconds: 10500),
      );

      h.expectLines('two', ['one']);
    });

    testWidgets('a +1 s offset delays the highlight', (tester) async {
      final h = _Harness(tester);
      h.dao.offsets[_track.id] = 1000;
      await h.pump(lookup: (_) async => fiveTenFifteen());
      await h.emit(
        current: _track,
        position: const Duration(milliseconds: 10500),
      );

      h.expectLines('one', ['two']);

      await h.emit(current: _track, position: const Duration(seconds: 11));

      h.expectLines('two', ['one']);
    });

    testWidgets('a tap seeks to the shown time (line time + offset)', (
      tester,
    ) async {
      final h = _Harness(tester);
      h.dao.offsets[_track.id] = 1000;
      await h.pump(lookup: (_) async => fiveTenFifteen());
      await h.emit(current: _track);

      await tester.tap(find.text('two'));
      await tester.pump();

      expect(h.player.seeked, const Duration(seconds: 11));
    });

    testWidgets('sheet buttons step by 0.5 s, save, and reset', (tester) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => fiveTenFifteen());
      await h.emit(current: _track);
      await openOptions(tester);

      expect(find.text('Lyrics options'), findsOneWidget);
      expect(find.text('0.0 s'), findsOneWidget);
      final reset = find.widgetWithText(TextButton, 'Reset');
      expect(tester.widget<TextButton>(reset).onPressed, isNull);

      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('Later 0.5 seconds'));
        await tester.pump();
      }
      expect(find.text('+1.5 s'), findsOneWidget);
      expect(h.dao.offsets[_track.id], 1500);

      await tester.tap(find.byTooltip('Earlier 0.5 seconds'));
      await tester.pump();
      expect(find.text('+1.0 s'), findsOneWidget);

      await tester.tap(reset);
      await tester.pump();
      expect(find.text('0.0 s'), findsOneWidget);
      expect(h.dao.offsets[_track.id], 0);

      await tester.tap(find.byTooltip('Earlier 0.5 seconds'));
      await tester.pump();
      expect(find.text('-0.5 s'), findsOneWidget);
    });

    testWidgets('romanize adds a Latin line only under Arabic-script lines', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => fiveTenFifteen());
      await h.emit(current: _track);
      expect(find.text('slam dust'), findsNothing);

      await openOptions(tester);
      await tester.tap(find.text('Romanize Arabic and Persian'));
      await _settleUi(tester);
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await _settleUi(tester);

      expect(find.text('slam dust'), findsOneWidget);
      expect(find.text('سلام دوست'), findsOneWidget);
      // Latin lines get nothing extra: one Text each.
      expect(find.text('one'), findsOneWidget);
      expect(find.text('two'), findsOneWidget);
      // Same line count: three seekable rows.
      expect(find.bySemanticsLabel(RegExp('^Seek to ')), findsNWidgets(3));
    });

    testWidgets('romanize is disabled when there is no Arabic script', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => _synced());
      await h.emit(current: _track);
      await openOptions(tester);

      expect(
        find.text('No Arabic or Persian text in these lyrics'),
        findsOneWidget,
      );
      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.onChanged, isNull);
    });

    testWidgets('plain lyrics hide Timing and romanize per paragraph', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(
        lookup: (_) async => const Lyrics(
          source: 'embedded',
          plain: 'سلام\nدوست\n\nhello there',
        ),
      );
      await openOptions(tester);

      expect(find.text('Timing'), findsNothing);
      await tester.tap(find.text('Romanize Arabic and Persian'));
      await _settleUi(tester);
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await _settleUi(tester);

      expect(find.text('slam\ndust'), findsOneWidget);
      expect(find.text('hello there'), findsOneWidget);
    });

    testWidgets('no overflow at 360 dp and text scale 1.3', (tester) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => fiveTenFifteen(), textScale: 1.3);
      await h.emit(
        current: _track,
        position: const Duration(milliseconds: 15500),
      );
      await openOptions(tester);
      await tester.tap(find.text('Romanize Arabic and Persian'));
      await _settleUi(tester);
      await tester.tap(find.byTooltip('Later 0.5 seconds'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await _settleUi(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('slam dust'), findsOneWidget);
    });
  });

  group('follows the playing track', () {
    // Lyrics per track id, so a wrong song shows up as wrong text.
    Future<Lyrics?> perTrack(LyricsRequest req) async => Lyrics(
      source: 'lrclib',
      lines: parseLrc(
        req.trackId == _other.id
            ? '[00:01.00]other first\n[00:03.00]other second\n'
            : '[00:01.00]first\n[00:02.00]second\n[00:04.00]third\n',
      ),
    );

    testWidgets('switches title and lyrics when the song changes', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: perTrack);
      await h.emit(current: _track);
      expect(find.text('Song'), findsOneWidget);
      expect(find.text('second'), findsOneWidget);

      await h.emit(current: _other);
      await tester.pump();

      expect(find.text('Other'), findsOneWidget);
      expect(find.text('Song'), findsNothing);
      expect(find.text('other second'), findsOneWidget);
      expect(find.text('second'), findsNothing);
      expect(h.requests.last.trackId, _other.id);
    });

    testWidgets('a song opened from its own menu stays until playback moves', (
      tester,
    ) async {
      // Opened for _track, but _other is what plays when the page appears and
      // then playback moves on to _track: it follows from there.
      final h = _Harness(tester);
      h.player.snap = PlayerSnapshot(queue: [_other], index: 0, playing: true);
      await h.pump(lookup: perTrack);
      expect(find.text('second'), findsOneWidget);

      await h.emit(current: _track);
      await tester.pump();
      expect(find.text('Song'), findsOneWidget);

      await h.emit(current: _other);
      await tester.pump();
      expect(find.text('other second'), findsOneWidget);
    });

    testWidgets('play / pause controls the real player after a song change', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: perTrack);
      await h.emit(current: _track);
      await h.emit(current: _other);

      // The playing song is _other: the button pauses it and never restarts
      // the song the page was opened with.
      await tester.tap(find.bySemanticsLabel('Pause'));
      await tester.pump();

      expect(h.player.toggles, 1);
      expect(h.player.played, isEmpty);
    });

    testWidgets('previous and next drive the player', (tester) async {
      final h = _Harness(tester);
      await h.pump(lookup: perTrack);
      await h.emit(current: _track);

      await tester.tap(find.byTooltip('Next'));
      await tester.tap(find.byTooltip('Previous'));
      await tester.pump();

      expect(h.player.nexts, 1);
      expect(h.player.previouses, 1);
    });

    testWidgets('the scrubber seeks the playing song', (tester) async {
      final h = _Harness(tester);
      await h.pump(lookup: perTrack);
      await h.emit(current: _other);

      final bar = find.byType(WavySeekBar);
      await tester.tapAt(tester.getCenter(bar));
      await tester.pump();

      // Half of the 3 minute duration the player reports.
      expect(h.player.seeked, const Duration(seconds: 90));
    });

    testWidgets('with nothing playing it shows the given song and plays it', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: perTrack);

      expect(find.text('Song'), findsOneWidget);
      expect(find.text('second'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Play'));
      await tester.pump();

      expect(h.player.played, [
        [_track],
      ]);
      expect(h.player.toggles, 0);
    });

    testWidgets('source and options buttons use the current song', (
      tester,
    ) async {
      final h = _Harness(tester);
      h.dao.offsets[_other.id] = 1500;
      await h.pump(lookup: perTrack);
      await h.emit(current: _track);
      await h.emit(current: _other);
      await tester.pump();

      await tester.tap(find.byTooltip('Lyrics options'));
      await _settleUi(tester);

      // The sheet shows the new song's saved offset, not the first song's.
      expect(find.text('+1.5 s'), findsOneWidget);
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await _settleUi(tester);

      await tester.tap(find.byTooltip('Lyrics source'));
      await _settleUi(tester);
      expect(find.text('Lyrics source'), findsOneWidget);
    });

    testWidgets('missing lyrics keep the controls usable', (tester) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => null);
      await h.emit(current: _track);

      expect(find.text('No lyrics found'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await tester.pump();
      expect(h.player.toggles, 1);
      // Source picker is still reachable to try another provider.
      expect(find.byTooltip('Lyrics source'), findsOneWidget);
    });
  });

  testWidgets('Material shows the shared layout and drags down to dismiss', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(lookup: (_) async => _long());
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => LyricsScreen(track: _track),
            ),
          ),
    );
    await _settleUi(tester);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byTooltip('Lyrics source'), findsWidgets);
    expect(find.byType(AppleScrubber), findsWidgets);

    final g = await tester.startGesture(
      tester.getCenter(find.byType(AppleGrabber).last),
    );
    await g.moveBy(const Offset(0, 60));
    await g.moveBy(const Offset(0, 400));
    await g.up();
    await _settleUi(tester);
    expect(find.byType(LyricsScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets(
    'the lyrics route is not opaque: the page beneath stays up while dragged',
    (tester) async {
      final h = _Harness(tester);
      await h.pump(
        lookup: (_) async => _long(),
        home: const Scaffold(body: Center(child: Text('underlying page'))),
      );
      unawaited(
        Navigator.of(tester.element(find.text('underlying page')))
            .push(lyricsRoute(_track)),
      );
      await _settleUi(tester);
      expect(
        ModalRoute.of(tester.element(find.byType(LyricsScreen)))!.opaque,
        isFalse,
      );
      expect(find.text('underlying page'), findsOneWidget);

      final g = await tester.startGesture(
        tester.getCenter(find.byType(AppleGrabber).last),
      );
      await g.moveBy(const Offset(0, 60));
      await g.moveBy(const Offset(0, 120));
      await tester.pump();
      // Mid-drag the lyrics page is still moving and the page under it is
      // still in the tree, so the gap around the shrinking page is not black.
      expect(find.byType(LyricsScreen), findsOneWidget);
      expect(find.text('underlying page'), findsOneWidget);

      await g.moveBy(const Offset(0, 300));
      await g.up();
      await _settleUi(tester);
      expect(find.byType(LyricsScreen, skipOffstage: false), findsNothing);
      expect(find.text('underlying page'), findsOneWidget);
    },
  );

  group('Apple style', () {
    final apple = AppTheme.buildApple(Brightness.dark);

    Color? colorOf(WidgetTester tester, String text) => tester
        .widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        )
        .style
        .color;

    group('drag to dismiss', () {
      Future<void> openOnTop(WidgetTester tester, _Harness h) async {
        await h.pump(lookup: (_) async => _long(), theme: apple);
        unawaited(
          tester
              .state<NavigatorState>(find.byType(Navigator))
              .push(
                MaterialPageRoute<void>(
                  builder: (_) => LyricsScreen(track: _track),
                ),
              ),
        );
        await _settleUi(tester);
        expect(
          find.byType(LyricsScreen, skipOffstage: false),
          findsNWidgets(2),
        );
      }

      double pageTop(WidgetTester tester) => tester
          .getTopLeft(find.byKey(const ValueKey('lyrics-drag-header')).last)
          .dy;

      testWidgets('dragging the handle follows the finger and dismisses', (
        tester,
      ) async {
        final h = _Harness(tester);
        await openOnTop(tester, h);
        final rest = pageTop(tester);
        final g = await tester.startGesture(
          tester.getCenter(find.byType(AppleGrabber).last),
        );
        await g.moveBy(const Offset(0, 60));
        await g.moveBy(const Offset(0, 100));
        await tester.pump();
        expect(pageTop(tester) - rest, closeTo(100, 20));
        await g.moveBy(const Offset(0, 300));
        await g.up();
        await _settleUi(tester);
        expect(find.byType(LyricsScreen, skipOffstage: false), findsOneWidget);
      });

      testWidgets('a short drag snaps back', (tester) async {
        final h = _Harness(tester);
        await openOnTop(tester, h);
        final rest = pageTop(tester);
        final g = await tester.startGesture(
          tester.getCenter(find.byType(AppleGrabber).last),
        );
        await g.moveBy(const Offset(0, 60));
        await g.moveBy(const Offset(0, 60));
        await tester.pump();
        expect(pageTop(tester) - rest, greaterThan(40));
        await g.up();
        await _settleUi(tester);
        expect(
          find.byType(LyricsScreen, skipOffstage: false),
          findsNWidgets(2),
        );
        expect(pageTop(tester), closeTo(rest, 0.5));
      });

      testWidgets('a fast fling on the header dismisses', (tester) async {
        final h = _Harness(tester);
        await openOnTop(tester, h);
        await tester.fling(
          find.byType(AppleGrabber).last,
          const Offset(0, 120),
          2000,
        );
        await _settleUi(tester);
        expect(find.byType(LyricsScreen, skipOffstage: false), findsOneWidget);
      });

      testWidgets('pulling the list down at its top dismisses', (tester) async {
        final h = _Harness(tester);
        await openOnTop(tester, h);
        // Nothing playing: the list rests at its top.
        final list = find.byType(ListView).last;
        final rest = pageTop(tester);
        final g = await tester.startGesture(tester.getCenter(list));
        await g.moveBy(const Offset(0, 40));
        await g.moveBy(const Offset(0, 150));
        await tester.pump();
        expect(pageTop(tester) - rest, greaterThan(100));
        await g.moveBy(const Offset(0, 300));
        await g.up();
        await _settleUi(tester);
        expect(find.byType(LyricsScreen, skipOffstage: false), findsOneWidget);
      });
    });

    testWidgets('active line is white, the others dimmed, all bold', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => _synced(), theme: apple);
      await h.emit(
        current: _track,
        position: const Duration(milliseconds: 2100),
      );

      expect(colorOf(tester, 'second'), OnArt.primary);
      expect(colorOf(tester, 'first'), OnArt.tertiary);
      expect(colorOf(tester, 'third'), OnArt.tertiary);
      final style = tester
          .widget<AnimatedDefaultTextStyle>(
            find
                .ancestor(
                  of: find.text('second'),
                  matching: find.byType(AnimatedDefaultTextStyle),
                )
                .first,
          )
          .style;
      expect(style.fontWeight, FontWeight.w800);
      expect(style.fontSize, 32);
    });

    testWidgets('active line springs up to 103 % and the rest blur', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => _synced(), theme: apple);
      await h.emit(
        current: _track,
        position: const Duration(milliseconds: 2100),
      );

      double scaleOf(String text) => tester
          .widget<AnimatedScale>(
            find
                .ancestor(
                  of: find.text(text),
                  matching: find.byType(AnimatedScale),
                )
                .first,
          )
          .scale;
      Finder blurOf(String text) => find.ancestor(
        of: find.text(text),
        matching: find.byType(ImageFiltered),
      );

      await tester.pump(const Duration(milliseconds: 500));
      expect(scaleOf('second'), 1.03);
      expect(scaleOf('first'), 1);
      expect(blurOf('second'), findsNothing);
      expect(blurOf('first'), findsOneWidget);
      expect(blurOf('third'), findsOneWidget);
    });

    testWidgets('tapping a line seeks; the dots show for an empty line', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(
        lookup: (_) async => Lyrics(
          source: 'lrclib',
          lines: parseLrc('[00:01.00]first\n[00:03.00]\n[00:06.00]last\n'),
        ),
        theme: apple,
      );
      await h.emit(current: _track);

      expect(find.byKey(const ValueKey('instrumental-dots')), findsOneWidget);
      await tester.tap(find.text('last'));
      await tester.pump();
      expect(h.player.seeked, const Duration(seconds: 6));
    });

    testWidgets('follows the song and the transport controls the player', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => _synced(), theme: apple);
      await h.emit(current: _track);
      await h.emit(current: _other);
      await tester.pump();

      expect(find.text('Other'), findsOneWidget);
      expect(h.requests.last.trackId, _other.id);

      await tester.tap(find.bySemanticsLabel('Pause'));
      await tester.tap(find.bySemanticsLabel('Next'));
      await tester.tap(find.bySemanticsLabel('Previous'));
      await tester.pump();
      expect(h.player.toggles, 1);
      expect(h.player.nexts, 1);
      expect(h.player.previouses, 1);
      expect(h.player.played, isEmpty);

      // Elapsed and remaining time under the scrubber.
      expect(find.text('0:00'), findsOneWidget);
      expect(find.text('-3:00'), findsOneWidget);
    });

    testWidgets('missing and loading lyrics render without errors', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => null, theme: apple);
      await h.emit(current: _track);

      expect(find.text('No lyrics found'), findsOneWidget);
      expect(find.byTooltip('Lyrics source'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('offline shows an error with Retry that loads again', (
    tester,
  ) async {
    final h = _Harness(tester);
    var calls = 0;
    await h.pump(
      lookup: (_) async {
        calls++;
        if (calls == 1) throw const LyricsUnavailableException('offline');
        return _synced();
      },
    );

    expect(find.textContaining("Couldn't reach LRCLIB"), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();

    expect(calls, 2);
    expect(find.text('second'), findsOneWidget);
  });
}
