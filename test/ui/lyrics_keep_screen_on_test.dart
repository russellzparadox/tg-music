import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/data/lyrics_dao.dart';
import 'package:tg_music/platform/keep_screen_on.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../lyrics/lyrics_fixtures.dart';

class _FakePlayer extends Fake implements PlayerService {
  _FakePlayer(this._controller);

  final StreamController<PlayerSnapshot> _controller;
  PlayerSnapshot snap = const PlayerSnapshot();

  @override
  PlayerSnapshot get snapshot => snap;

  @override
  Stream<PlayerSnapshot> get snapshots => _controller.stream;
}

class _FakeDao extends Fake implements LyricsDao {
  @override
  Future<int> offsetMs(String trackId) async => 0;

  @override
  Future<void> setOffsetMs(String trackId, int ms) async {}
}

final _track = lyricsTrack();

const _channel = MethodChannel(KeepScreenOn.channelName);

/// Records every value the lyrics page sends over the screen channel.
class _Recorder {
  final List<bool> calls = [];
}

void main() {
  late StreamController<PlayerSnapshot> controller;
  late _FakePlayer player;
  late _Recorder rec;

  setUp(() {
    controller = StreamController<PlayerSnapshot>.broadcast();
    player = _FakePlayer(controller);
    rec = _Recorder();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'setKeepOn') rec.calls.add(call.arguments as bool);
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    await controller.close();
  });

  PlayerSnapshot snapshot({required bool playing}) => PlayerSnapshot(
    queue: [_track],
    index: 0,
    playing: playing,
    duration: const Duration(minutes: 3),
  );

  Future<void> pumpHome(WidgetTester tester, {required bool playing}) async {
    player.snap = snapshot(playing: playing);
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerServiceProvider.overrideWithValue(player),
          playerSnapshotProvider.overrideWith((ref) => controller.stream),
          lyricsDaoProvider.overrideWithValue(_FakeDao()),
          lyricsProvider.overrideWith((ref, req) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      Navigator.of(context).push(lyricsRoute(_track)),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openLyrics(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> closeLyrics(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(LyricsScreen))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> setPlaying(WidgetTester tester, bool playing) async {
    player.snap = snapshot(playing: playing);
    controller.add(player.snap);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('opening lyrics while playing keeps the screen on', (
    tester,
  ) async {
    await pumpHome(tester, playing: true);
    expect(rec.calls, isEmpty);

    await openLyrics(tester);
    expect(rec.calls, [true]);
  });

  testWidgets('opening lyrics while paused does not keep the screen on', (
    tester,
  ) async {
    await pumpHome(tester, playing: false);
    await openLyrics(tester);
    expect(rec.calls, isEmpty);
  });

  testWidgets('pause turns it off, resume turns it on again', (tester) async {
    await pumpHome(tester, playing: true);
    await openLyrics(tester);
    expect(rec.calls, [true]);

    await setPlaying(tester, false);
    expect(rec.calls, [true, false]);

    await setPlaying(tester, true);
    expect(rec.calls, [true, false, true]);
  });

  testWidgets('closing the lyrics page turns it off', (tester) async {
    await pumpHome(tester, playing: true);
    await openLyrics(tester);
    expect(rec.calls, [true]);

    await closeLyrics(tester);
    expect(rec.calls, [true, false]);
  });

  testWidgets('covering the lyrics page with another route turns it off', (
    tester,
  ) async {
    await pumpHome(tester, playing: true);
    await openLyrics(tester);
    expect(rec.calls, [true]);

    final navigator = Navigator.of(tester.element(find.byType(LyricsScreen)));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('cover')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(rec.calls, [true, false]);

    // Uncovering the lyrics page puts it back on top, still playing.
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(rec.calls, [true, false, true]);
  });

  testWidgets('going to the background releases it, foreground re-applies', (
    tester,
  ) async {
    await pumpHome(tester, playing: true);
    await openLyrics(tester);
    expect(rec.calls, [true]);

    void lifecycle(AppLifecycleState state) => TestWidgetsFlutterBinding
        .instance
        .handleAppLifecycleStateChanged(state);

    // Real Android order: resumed -> inactive -> hidden -> paused.
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    await tester.pump();
    expect(rec.calls, [true, false]);

    // Back: paused -> hidden -> inactive -> resumed.
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(rec.calls, [true, false, true]);
  });

  testWidgets('repeated playing updates send no duplicate calls', (
    tester,
  ) async {
    await pumpHome(tester, playing: true);
    await openLyrics(tester);
    await setPlaying(tester, true);
    await setPlaying(tester, true);
    expect(rec.calls, [true]);
  });

  testWidgets('a missing native side never throws', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          throw PlatformException(code: 'boom');
        });
    await pumpHome(tester, playing: true);
    await openLyrics(tester);
    await closeLyrics(tester);
    expect(tester.takeException(), isNull);
  });
}
