import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/share/clip_service.dart';
import 'package:tg_music/share/clip_tab.dart';
import 'package:tg_music/share/share_service.dart';
import 'package:tg_music/share/share_style.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/ui_providers.dart';

import '../lyrics/lyrics_fixtures.dart';

const _line1 = LyricLine(time: Duration(seconds: 10), text: 'one');
const _line2 = LyricLine(time: Duration(seconds: 20), text: 'two');
const _line3 = LyricLine(time: Duration(seconds: 30), text: 'three');
const _line4 = LyricLine(time: Duration(seconds: 42), text: 'hello');
const _line5 = LyricLine(time: Duration(seconds: 50), text: 'world');

/// Records the encode call and answers with [result], or throws [error], or
/// waits for [gate] when one is given (to test Cancel).
class _FakeClip extends ClipService {
  _FakeClip({this.result = '/share/clip.mp4', this.error, this.gate});

  final String result;
  final Object? error;
  final Completer<void>? gate;
  final calls = <Map<String, Object?>>[];
  bool cancelled = false;

  @override
  Future<String> encode({
    required String audioPath,
    required int startMs,
    required int durationMs,
    required String backgroundPng,
    required List<ClipLyricLine> lyrics,
    required String title,
    required String artist,
    required String outPath,
    ClipTextStyle style = const ClipTextStyle(),
  }) async {
    calls.add({
      'audioPath': audioPath,
      'startMs': startMs,
      'durationMs': durationMs,
      'backgroundPng': backgroundPng,
      'lyrics': lyrics,
      'title': title,
      'artist': artist,
      'outPath': outPath,
      'style': style,
    });
    if (gate != null) await gate!.future;
    if (error != null) throw error!;
    return result;
  }

  @override
  Stream<double> get progress => const Stream<double>.empty();

  @override
  Future<void> cancel() async {
    cancelled = true;
    if (gate != null && !gate!.isCompleted) {
      gate!.completeError(const ClipCancelledException());
    }
  }
}

class _FakeShare extends ShareService {
  _FakeShare(this.dir) : super(tempDirPath: () async => dir.path);

  final Directory dir;
  final shared = <({String path, String mime, String? text, bool telegram})>[];

  @override
  Future<Directory> shareDirectory() async => dir;

  @override
  Future<bool> shareFile({
    required String path,
    required String mimeType,
    String? text,
    bool preferTelegram = false,
  }) async {
    shared.add((
      path: path,
      mime: mimeType,
      text: text,
      telegram: preferTelegram,
    ));
    return true;
  }
}

Track _track({String? localPath = '/songs/song.mp3'}) => lyricsTrack(
  title: 'Song',
  artist: 'Band',
  duration: const Duration(minutes: 3, seconds: 5),
  localPath: localPath,
);

void main() {
  group('clipLengthMs', () {
    test('uses the chosen length for a long song', () {
      expect(clipLengthMs(185000, 15), 15000);
      expect(clipLengthMs(185000, 30), 30000);
    });

    test('uses the whole song when it is shorter than the clip', () {
      expect(clipLengthMs(12000, 15), 12000);
    });

    test('keeps the chosen length when the song length is unknown', () {
      expect(clipLengthMs(0, 30), 30000);
    });
  });

  group('maxClipStartMs', () {
    test('leaves room for a whole clip at the end', () {
      expect(maxClipStartMs(185000, 15000), 170000);
    });

    test('is zero when the clip is as long as the song', () {
      expect(maxClipStartMs(12000, 12000), 0);
    });
  });

  group('selectedLineTimeMs', () {
    test('is the time of the first selected line', () {
      expect(
        selectedLineTimeMs(
          [_line1, _line4, _line5],
          const ['hello', 'world'],
          0,
        ),
        42000,
      );
    });

    test('adds the lyrics offset', () {
      expect(selectedLineTimeMs([_line4], const ['hello'], 500), 42500);
    });

    test('ignores surrounding spaces in the text', () {
      expect(selectedLineTimeMs([_line4], const [' hello '], 0), 42000);
    });

    test('is null when nothing is selected or the line is not found', () {
      expect(selectedLineTimeMs([_line4], const [], 0), isNull);
      expect(selectedLineTimeMs([_line4], const ['missing'], 0), isNull);
    });
  });

  group('defaultClipStartMs', () {
    test('prefers the selected line', () {
      expect(
        defaultClipStartMs(
          selectedLineMs: 42000,
          playbackMs: 5000,
          maxStartMs: 170000,
        ),
        42000,
      );
    });

    test('then the playback position of the playing song', () {
      expect(defaultClipStartMs(playbackMs: 5000, maxStartMs: 170000), 5000);
    });

    test('else the beginning of the song', () {
      expect(defaultClipStartMs(maxStartMs: 170000), 0);
    });

    test('is kept inside the song', () {
      expect(
        defaultClipStartMs(selectedLineMs: 300000, maxStartMs: 170000),
        170000,
      );
    });
  });

  group('clipLyricsFor', () {
    final lines = [_line1, _line2, _line3, _line4, _line5];

    test('takes the line active at the start and the lines in the window', () {
      final out = clipLyricsFor(
        lines: lines,
        offsetMs: 0,
        startMs: 25000,
        durationMs: 15000,
      );
      expect(
        [for (final l in out) (l.timeMs, l.text)],
        [(20000, 'two'), (30000, 'three')],
      );
    });

    test('stops before the end of the window', () {
      final out = clipLyricsFor(
        lines: lines,
        offsetMs: 0,
        startMs: 30000,
        durationMs: 15000,
      );
      expect([for (final l in out) l.text], ['three', 'hello']);
    });

    test('applies the offset to the song times', () {
      final out = clipLyricsFor(
        lines: lines,
        offsetMs: 2000,
        startMs: 40000,
        durationMs: 15000,
      );
      expect(
        [for (final l in out) (l.timeMs, l.text)],
        [(32000, 'three'), (44000, 'hello'), (52000, 'world')],
      );
    });

    test('starts at the first line when no line began before the start', () {
      final out = clipLyricsFor(
        lines: lines,
        offsetMs: 0,
        startMs: 0,
        durationMs: 15000,
      );
      expect([for (final l in out) l.text], ['one']);
    });

    test('is empty when there are no lines', () {
      expect(
        clipLyricsFor(
          lines: const [],
          offsetMs: 0,
          startMs: 0,
          durationMs: 15000,
        ),
        isEmpty,
      );
    });
  });

  group('clipLeadStartMs', () {
    test('starts 300 ms before the line', () {
      expect(clipLeadStartMs(42000), 41700);
    });

    test('is never below zero', () {
      expect(clipLeadStartMs(100), 0);
      expect(clipLeadStartMs(0), 0);
    });
  });

  group('snapClipWindow', () {
    test('ends at the start of the line after the last line in the window', () {
      final w = snapClipWindow(
        timesMs: const [0, 10000, 20000],
        startMs: 5000,
        wantedMs: 15000,
        songMs: 120000,
      );
      expect(w.startMs, 5000);
      expect(w.endMs, 20000);
      expect(w.durationMs, 15000);
      expect(w.trimmed, isFalse);
    });

    test('ends six seconds after the last line when no line follows it', () {
      ClipWindow snap(int songMs) => snapClipWindow(
        timesMs: const [0, 10000],
        startMs: 5000,
        wantedMs: 15000,
        songMs: songMs,
      );
      expect(snap(120000).endMs, 16000);
      expect(snap(12000).endMs, 12000, reason: 'never past the song');
      expect(snap(0).endMs, 16000, reason: 'an unknown length does not cap');
    });

    test('keeps the wanted end when no line begins in the window', () {
      final w = snapClipWindow(
        timesMs: const [0, 60000],
        startMs: 20000,
        wantedMs: 15000,
        songMs: 120000,
      );
      expect(w.endMs, 35000);
    });

    test('snaps back to the previous line start when the end is over 60 s', () {
      final w = snapClipWindow(
        timesMs: const [0, 5000, 70000],
        startMs: 0,
        wantedMs: 15000,
        songMs: 120000,
      );
      expect(w.endMs, 5000);
      expect(w.trimmed, isTrue);
    });

    test('cuts a single line longer than 60 s at the cap', () {
      final w = snapClipWindow(
        timesMs: const [0, 90000],
        startMs: 0,
        wantedMs: 15000,
        songMs: 120000,
      );
      expect(w.endMs, 60000);
      expect(w.trimmed, isTrue);
    });
  });

  group('lyricRangeWindow', () {
    test('runs from 300 ms before the first line to the next line start', () {
      final w = lyricRangeWindow(
        timesMs: const [10000, 20000, 42000, 50000, 70000],
        range: (first: 2, last: 2),
        songMs: 185000,
      );
      expect(w, isNotNull);
      expect(w!.startMs, 41700);
      expect(w.endMs, 50000);
    });

    test('covers every picked line to the one after the last', () {
      final w = lyricRangeWindow(
        timesMs: const [10000, 20000, 42000, 50000, 70000],
        range: (first: 2, last: 3),
        songMs: 185000,
      );
      expect(w!.startMs, 41700);
      expect(w.endMs, 70000);
    });

    test('is null when the range would be over 60 s', () {
      expect(
        lyricRangeWindow(
          timesMs: const [0, 5000, 70000],
          range: (first: 0, last: 1),
          songMs: 120000,
        ),
        isNull,
      );
    });
  });

  group('matchedLyricRange', () {
    test('spans the first to the last matching line', () {
      expect(
        matchedLyricRange(
          [_line1, _line2, _line3, _line4, _line5],
          const ['world', 'one'],
        ),
        (first: 0, last: 4),
      );
    });

    test('is null when nothing matches or the texts are blank', () {
      final lines = [_line1, _line2];
      expect(matchedLyricRange(lines, const ['missing']), isNull);
      expect(matchedLyricRange(lines, const ['  ']), isNull);
      expect(matchedLyricRange(lines, const []), isNull);
    });
  });

  group('clipTextStyleFor', () {
    test('uses white text and start alignment on the classic style', () {
      final style = clipTextStyleFor(ShareStyle.classic, null);
      expect(style.textArgb, 0xFFFFFFFF);
      expect(style.dimArgb, 0x99FFFFFF);
      expect(style.align, ClipTextAlign.start);
    });

    test('uses ink text and centred lines on the light Polaroid style', () {
      final style = clipTextStyleFor(ShareStyle.polaroid, null);
      expect(style.textArgb, 0xFF1C1A17);
      expect(style.align, ClipTextAlign.center);
    });
  });

  group('clipClock', () {
    test('formats minutes and seconds', () {
      expect(clipClock(0), '0:00');
      expect(clipClock(65999), '1:05');
      expect(clipClock(185000), '3:05');
    });
  });

  group('clipErrorText', () {
    test('names the busy and bad-argument cases, and falls back', () {
      expect(
        clipErrorText(const ClipException('BUSY')),
        'Another clip is still being made. Try again in a moment.',
      );
      expect(
        clipErrorText(const ClipException('BAD_ARGS')),
        "This song can't be clipped. Try another part of it.",
      );
      expect(
        clipErrorText(const ClipException('ENCODE_FAILED')),
        "Couldn't make the clip. Try again.",
      );
    });
  });

  group('ClipTab', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('clip_tab_test');
    });

    tearDown(() {
      dir.deleteSync(recursive: true);
    });

    Future<void> pumpTab(
      WidgetTester tester, {
      required _FakeClip clip,
      required _FakeShare share,
      Track? track,
      List<String> lyricLines = const [],
      Lyrics? lyrics,
      PlayerSnapshot player = const PlayerSnapshot(),
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clipServiceProvider.overrideWithValue(clip),
            shareServiceProvider.overrideWithValue(share),
            playerStateProvider.overrideWith((ref) => player),
            lyricsProvider.overrideWith((ref, request) async => lyrics),
            lyricsLocalProvider.overrideWith((ref, id) async => null),
            clipBackgroundRendererProvider.overrideWithValue(
              (context, t, directory, {required style, dominant}) async =>
                  File('${directory.path}/bg.png'),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ClipTab(
                  track: track ?? _track(),
                  lyricLines: lyricLines,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final synced = Lyrics(
      lines: const [_line1, _line2, _line3, _line4, _line5],
      source: 'lrclib',
    );

    testWidgets('starts at the beginning and offers 15 s and 30 s', (
      tester,
    ) async {
      await pumpTab(tester, clip: _FakeClip(), share: _FakeShare(dir));

      expect(find.text('15 s'), findsOneWidget);
      expect(find.text('30 s'), findsOneWidget);
      expect(find.text('0:00 – 0:15'), findsOneWidget);
      expect(find.text('Create clip'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('starts at the first selected lyric line', (tester) async {
      await pumpTab(
        tester,
        clip: _FakeClip(),
        share: _FakeShare(dir),
        lyrics: synced,
        lyricLines: const ['hello', 'world'],
      );

      // 0.3 s before "hello", ending where the line after "world" would start,
      // or six seconds after "world" when no line follows it.
      expect(find.text('0:41 – 0:56'), findsOneWidget);
      expect(find.text('0:14'), findsOneWidget);
      expect(find.text('hello'), findsOneWidget);
      expect(find.text('world'), findsOneWidget);
    });

    testWidgets('starts at the playback position of the playing song', (
      tester,
    ) async {
      final track = _track();
      await pumpTab(
        tester,
        clip: _FakeClip(),
        share: _FakeShare(dir),
        track: track,
        player: PlayerSnapshot(
          queue: [track],
          index: 0,
          position: const Duration(seconds: 90),
        ),
      );

      expect(find.text('1:30 – 1:45'), findsOneWidget);
    });

    testWidgets('the 30 s option makes a longer window', (tester) async {
      await pumpTab(tester, clip: _FakeClip(), share: _FakeShare(dir));

      await tester.tap(find.text('30 s'));
      await tester.pumpAndSettle();

      expect(find.text('0:00 – 0:30'), findsOneWidget);
    });

    testWidgets('Create encodes the window and shares the MP4', (tester) async {
      final clip = _FakeClip(result: '${dir.path}/clip.mp4');
      final share = _FakeShare(dir);
      await pumpTab(
        tester,
        clip: clip,
        share: share,
        lyrics: synced,
        lyricLines: const ['hello'],
      );

      await tester.tap(find.text('Create clip'));
      await tester.pumpAndSettle();

      expect(clip.calls, hasLength(1));
      final call = clip.calls.single;
      expect(call['audioPath'], '/songs/song.mp3');
      expect(call['startMs'], 41700);
      expect(call['durationMs'], 8300);
      expect(call['title'], 'Song');
      expect(call['artist'], 'Band');
      expect(call['backgroundPng'], '${dir.path}/bg.png');
      expect(
        [
          for (final l in call['lyrics'] as List<ClipLyricLine>)
            (l.timeMs, l.text),
        ],
        [(30000, 'three'), (42000, 'hello')],
      );

      expect(share.shared, hasLength(1));
      expect(share.shared.single.path, '${dir.path}/clip.mp4');
      expect(share.shared.single.mime, 'video/mp4');
      expect(share.shared.single.telegram, isFalse);
      expect(share.shared.single.text, contains('Song - Band'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed encode shows the reason and no share', (
      tester,
    ) async {
      final share = _FakeShare(dir);
      await pumpTab(
        tester,
        clip: _FakeClip(error: const ClipException('BUSY')),
        share: share,
      );

      await tester.tap(find.text('Create clip'));
      await tester.pumpAndSettle();

      expect(
        find.text('Another clip is still being made. Try again in a moment.'),
        findsOneWidget,
      );
      expect(share.shared, isEmpty);
      expect(find.text('Create clip'), findsOneWidget);
    });

    testWidgets('Cancel stops the clip quietly and re-enables Create', (
      tester,
    ) async {
      final clip = _FakeClip(gate: Completer<void>());
      final share = _FakeShare(dir);
      await pumpTab(tester, clip: clip, share: share);

      // Not pumpAndSettle: the progress bar animates until the clip ends.
      await tester.tap(find.text('Create clip'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Create clip'), findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump();

      expect(clip.cancelled, isTrue);
      expect(share.shared, isEmpty);
      expect(find.text('Create clip'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Time mode snaps the shown end to the next line', (
      tester,
    ) async {
      await pumpTab(
        tester,
        clip: _FakeClip(),
        share: _FakeShare(dir),
        lyrics: synced,
      );

      await tester.tap(find.text('Time'));
      await tester.pumpAndSettle();

      expect(find.text('0:00 – 0:20'), findsOneWidget);
      expect(find.text('0:20'), findsOneWidget);
    });

    testWidgets(
      'Lyrics mode picks a range and Create encodes the snapped clip',
      (tester) async {
        final clip = _FakeClip(result: '${dir.path}/clip.mp4');
        await pumpTab(
          tester,
          clip: clip,
          share: _FakeShare(dir),
          lyrics: synced,
        );
        expect(find.text('Lyrics'), findsOneWidget);

        await tester.tap(find.text('hello'));
        await tester.pump();
        await tester.tap(find.text('world'));
        await tester.pump();
        expect(find.text('0:41 – 0:56'), findsOneWidget);

        await tester.tap(find.text('Create clip'));
        await tester.pumpAndSettle();

        final call = clip.calls.single;
        expect(call['startMs'], 41700);
        expect(call['durationMs'], 14300);
        expect(
          [
            for (final l in call['lyrics'] as List<ClipLyricLine>)
              (l.timeMs, l.text),
          ],
          [(30000, 'three'), (42000, 'hello'), (50000, 'world')],
        );
      },
    );

    testWidgets('extending past 60 s is blocked with a message', (
      tester,
    ) async {
      await pumpTab(
        tester,
        clip: _FakeClip(),
        share: _FakeShare(dir),
        lyrics: Lyrics(
          lines: const [
            LyricLine(time: Duration.zero, text: 'a'),
            LyricLine(time: Duration(seconds: 5), text: 'b'),
            LyricLine(time: Duration(seconds: 70), text: 'c'),
          ],
          source: 'lrclib',
        ),
      );

      await tester.tap(find.text('a'));
      await tester.pump();
      await tester.tap(find.text('c'));
      await tester.pump();

      expect(find.text('Clips can be up to 60 seconds'), findsOneWidget);
      expect(find.text('0:00 – 0:05'), findsOneWidget);
    });
  });
}
