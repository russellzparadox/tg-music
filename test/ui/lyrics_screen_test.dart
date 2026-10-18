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
import 'package:tg_music/ui/widgets/player/on_art.dart';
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
  Future<void> previous() async => previouses++;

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
  testWidgets('the active line is bold and follows the position', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(lookup: (_) async => _synced());
    await h.emit(current: _track, position: const Duration(milliseconds: 2100));

    expect(h.weightOf('second'), FontWeight.w700);
    expect(h.weightOf('first'), FontWeight.w600);

    await h.emit(current: _track, position: const Duration(milliseconds: 4500));

    expect(h.weightOf('third'), FontWeight.w700);
    expect(h.weightOf('second'), FontWeight.w600);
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
      await tester.pumpAndSettle();
    }

    testWidgets('with no offset line 2 is active at 10.5 s', (tester) async {
      final h = _Harness(tester);
      await h.pump(lookup: (_) async => fiveTenFifteen());
      await h.emit(
        current: _track,
        position: const Duration(milliseconds: 10500),
      );

      expect(h.weightOf('two'), FontWeight.w700);
      expect(h.weightOf('one'), FontWeight.w600);
    });

    testWidgets('a +1 s offset delays the highlight', (tester) async {
      final h = _Harness(tester);
      h.dao.offsets[_track.id] = 1000;
      await h.pump(lookup: (_) async => fiveTenFifteen());
      await h.emit(
        current: _track,
        position: const Duration(milliseconds: 10500),
      );

      expect(h.weightOf('one'), FontWeight.w700);
      expect(h.weightOf('two'), FontWeight.w600);

      await h.emit(current: _track, position: const Duration(seconds: 11));

      expect(h.weightOf('two'), FontWeight.w700);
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
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await tester.pumpAndSettle();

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
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await tester.pumpAndSettle();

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
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Later 0.5 seconds'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await tester.pumpAndSettle();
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
      await tester.pumpAndSettle();

      // The sheet shows the new song's saved offset, not the first song's.
      expect(find.text('+1.5 s'), findsOneWidget);
      Navigator.of(tester.element(find.text('Lyrics options'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Lyrics source'));
      await tester.pumpAndSettle();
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
