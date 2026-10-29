import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/automix.dart';
import 'package:tg_music/player/mix_deck.dart';
import 'package:tg_music/player/mix_fx.dart';
import 'package:tg_music/player/next_track_picker.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/fade_providers.dart';

import 'player_service_test.dart' show FakeAudioPlayer, FakeDownloads, FakeRepo;

class MainPlayer extends FakeAudioPlayer {
  final List<double> volumes = [];
  final List<double> speeds = [];
  final List<Duration> seeks = [];
  @override
  Future<void> setVolume(double v) async {
    volumes.add(v);
    volume = v;
  }

  @override
  Future<void> setSpeed(double v) async {
    speeds.add(v);
    speedValue = v;
  }

  Duration seekDelay = Duration.zero;
  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (position != null) seeks.add(position);
    if (seekDelay > Duration.zero) await Future<void>.delayed(seekDelay);
  }

  @override
  Duration? get duration => const Duration(seconds: 200);
  @override
  String? get playerId => 'main';

  // Tests raise playing changes (a call, unplugged headphones) through this.
  final playingCtrl = StreamController<bool>.broadcast();
  @override
  Stream<bool> get playingStream => playingCtrl.stream;
}

class FakeDeck implements MixVoice {
  Track? track;
  Duration? at;
  double? speed0;
  double? pitch0;
  bool played = false, released = false, paused = false, isFailed = false;
  Duration pos = Duration.zero;
  @override
  String? get playerId => 'deck';
  final List<double> volumes = [];
  final List<double> speeds = [];

  @override
  Future<void> prepare(
    Track t,
    Duration a,
    double s, {
    double pitch = 1,
  }) async {
    track = t;
    at = a;
    speed0 = s;
    pitch0 = pitch;
    pos = a;
    final gate = prepareGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> play() async {
    played = true;
    paused = false;
  }

  @override
  Future<void> pause() async => paused = true;
  @override
  bool get failed => isFailed;
  @override
  Duration get position => pos;
  @override
  Future<void> setVolume(double v) async => volumes.add(v);
  @override
  Future<void> setSpeed(double s) async => speeds.add(s);
  @override
  Future<void> release() async => released = true;
}

List<PhraseMark> djPhrases = const [];

/// Set by a test: the deck's prepare waits on it (a stuck load).
Completer<void>? prepareGate;

/// Set by a test: analysis lookups never answer.
bool lookupHangs = false;

/// A library that knows its songs by id (a streamed song now on disk).
class LibraryRows extends FakeRepo {
  LibraryRows(this.rows);
  final Map<String, Track> rows;
  @override
  Future<Track?> trackById(String id) async => rows[id];
}

num inBpm = 120;
num inLoud = -14;
num inIntroMs = 8000;

MixAnalysis analysis({num bpm = 120, num loud = -14, num intro = 8000}) =>
    MixAnalysis(
      keyIndex: 0,
      keyConfidence: 0.9,
      phrases: djPhrases,
      bpm: bpm,
      bpmConfidence: 0.9,
      beatMs: 500,
      firstBeatMs: 0,
      startMs: 0,
      endMs: 200000,
      introEndMs: intro,
      outroStartMs: 150000,
      loudnessDb: loud,
      durationMs: 200000,
    );

Future<void> pump() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late File file;
  late MainPlayer main;
  late PlayerService service;
  late List<FakeDeck> decks;
  late RecordingMixFx fx;
  var created = false;

  setUpAll(() {
    file = File(
      '${Directory.systemTemp.path}/tg_automix_${DateTime.now().microsecondsSinceEpoch}.mp3',
    )..writeAsBytesSync(List<int>.filled(64, 0));
  });
  tearDownAll(() {
    if (file.existsSync()) file.deleteSync();
  });

  Track track(String id, {bool local = true}) => Track(
    id: id,
    chatId: 1,
    messageId: int.parse(id.split('_').last),
    fileId: 7,
    remoteUniqueId: 'r$id',
    title: id,
    duration: const Duration(seconds: 200),
    fileSize: 0,
    mimeType: 'audio/mpeg',
    fileName: '$id.mp3',
    localPath: local ? file.path : null,
    dateAdded: DateTime(2024),
  );

  Future<void> start({
    bool withAnalysis = true,
    MixStyle style = MixStyle.smooth,
    NextTrackPicker? picker,
    Set<String> streamed = const {},
    Map<String, Track>? library,
  }) async {
    created = true;
    // The deck is created as soon as the plan is made, except in the test
    // that checks the planned state (AM-28).
    PlayerService.deckLoadLeadMs = 1 << 40;
    inBpm = 120;
    inLoud = -14;
    inIntroMs = 8000;
    SharedPreferences.setMockInitialValues({});
    await FadePrefs.set(FadeLength.automix);
    await FadePrefs.setMixStyle(style);
    await FadePrefs.setNextSong(NextSongMode.followQueue);
    FadePrefs.fallbackSeconds = 4;
    main = MainPlayer();
    decks = [];
    fx = RecordingMixFx();
    service = PlayerService(
      FakeDownloads(),
      library == null ? FakeRepo() : LibraryRows(library),
      player: main,
      mixDeckFactory: () {
        final d = FakeDeck();
        decks.add(d);
        return d;
      },
      analysisLookup: (t) async {
        if (lookupHangs) await Completer<void>().future;
        if (!withAnalysis) return null;
        return t.id == '1_1'
            ? analysis()
            : analysis(bpm: inBpm, loud: inLoud, intro: inIntroMs);
      },
      nextTrackPicker: picker,
      mixFx: fx,
    );
    await service.playQueue([
      for (final id in ['1_1', '1_2', '1_3'])
        track(id, local: !streamed.contains(id)),
    ]);
    main.volumes.clear();
  }

  tearDown(() async {
    if (created) await service.dispose();
    created = false;
    prepareGate = null;
    lookupHangs = false;
    PlayerService.mixLookupTimeout = const Duration(seconds: 30);
    PlayerService.mixDeckTimeout = const Duration(seconds: 10);
    PlayerService.deckLoadLeadMs = AutoMix.deckLoadLeadMs;
  });

  void at(int ms) => main.positions.add(Duration(milliseconds: ms));

  // The smooth plan for the analysis above: mix 12 s. The outro starts at
  // 150 s, but the exit is pulled to 15 s before the blend would end (174 s).
  const outStart = 174000, mix = 12000;

  test(
    'the deck takes the user pitch, so the overlap matches the main',
    () async {
      await start();
      main.pitchValue = 1.1;
      at(1000);
      await pump();
      expect(decks.single.pitch0, 1.1);
    },
  );

  test('skip silence keeps AutoMix off for the song', () async {
    await start();
    main.skipSilenceValue = true;
    at(1000);
    await pump();
    expect(decks, isEmpty);
  });

  test('prepares the deck early, starts it at the exit point', () async {
    await start();
    at(1000);
    await pump();
    expect(decks, hasLength(1));
    expect(decks.single.track!.id, '1_2');
    expect(decks.single.at, Duration.zero);
    expect(decks.single.played, isFalse);
    at(outStart - 1000);
    await pump();
    expect(decks.single.played, isFalse);
    at(outStart);
    await pump();
    expect(decks.single.played, isTrue);
    expect(service.snapshot.mixing, isTrue);
    expect(service.snapshot.index, 0);
  });

  test(
    'AM-29: no overlap where the effects cannot run (5.1 and the like)',
    () async {
      await start();
      fx.clockFn = (ids) => {'main': (posMs: 1000.0, playing: true, fx: false)};
      at(1000);
      await pump();
      expect(decks, isEmpty);
      expect(service.snapshot.mixing, isFalse);
      expect(service.snapshot.autoMixPicks, isEmpty);
    },
  );

  test('AM-30: changing the AutoMix style drops a prepared overlap', () async {
    await start();
    at(1000);
    await pump();
    expect(decks, hasLength(1));
    expect(decks.single.released, isFalse);
    await FadePrefs.setMixStyle(MixStyle.dj);
    await pump();
    expect(decks.single.released, isTrue);
    expect(service.snapshot.mixing, isFalse);
  });

  test('a far-off plan holds no deck until 30 s before its start', () async {
    await start();
    PlayerService.deckLoadLeadMs = AutoMix.deckLoadLeadMs;
    at(1000);
    await pump();
    expect(decks, isEmpty); // planned: no second player yet
    expect(service.snapshot.mixing, isFalse);
    at(outStart - 31000);
    await pump();
    expect(decks, isEmpty);
    at(outStart - 30000);
    await pump();
    expect(decks, hasLength(1));
    expect(decks.single.track!.id, '1_2');
    at(outStart);
    await pump();
    expect(decks.single.played, isTrue);
    expect(service.snapshot.mixing, isTrue);
  });

  test('volume automation runs on the fx gain, not on setVolume', () async {
    await start();
    at(1000);
    await pump();
    // The deck opens silent and band-limited before it is audible. This is
    // the one automate call of the deck without a position: sent at once.
    final opening = fx.calls.firstWhere(
      (c) =>
          c.kind == MixFxCallKind.automate &&
          c.playerId == 'deck' &&
          c.atMs == null,
    );
    expect(opening.steps.map((e) => e.param), [
      FxParam.gain,
      FxParam.bassDb,
      FxParam.lowCutHz,
    ]);
    expect(opening.steps.first.target, 0);
    expect(opening.steps.every((e) => e.rampMs == 0), isTrue);
    at(outStart);
    await pump();
    // Mix start: the deck takes its normal volume; its gain rises on the fx.
    expect(decks.single.volumes.single, closeTo(1.0, 1e-9));
    final gainIn = fx
        .steps('deck')
        .where((e) => e.param == FxParam.gain && e.target == 1)
        .single;
    expect(gainIn.shape, FxShape.sCurve);
    expect(gainIn.rampMs, 6000); // 3 bars of 2 s
    // The swap and the sweep of the outgoing song were scheduled with it.
    expect(
      fx.steps('main').where((e) => e.param == FxParam.bassDb).single.target,
      -40,
    );
    expect(
      fx.steps('deck').where((e) => e.param == FxParam.bassDb).last.target,
      0,
    );
    expect(
      fx.steps('main').where((e) => e.param == FxParam.gain).single.target,
      0,
    );
    // No volume ramps on the players during the mix.
    expect(main.volumes, isEmpty);
    expect(decks.single.volumes, hasLength(1));
  });

  test(
    'all batches are sent when the mix is ready, at their song positions',
    () async {
      await start();
      at(1000);
      await pump();
      // The deck's batches: the bass-swap fade-in at its start, the swap bar 3
      // bars (6 s) in. Song time, not the wall clock.
      final deck = fx.calls
          .where(
            (c) =>
                c.kind == MixFxCallKind.automate &&
                c.playerId == 'deck' &&
                c.atMs != null,
          )
          .toList();
      expect(deck.map((c) => c.atMs), [0.0, 6000.0]);
      expect(deck.first.steps, [
        const FxStep(FxParam.gain, 1, rampMs: 6000, shape: FxShape.sCurve),
      ]);
      expect(deck.last.steps.map((e) => e.param), [
        FxParam.bassDb,
        FxParam.lowCutHz,
      ]);
      // The outgoing song's swap and sweep, both on the exit's 3rd bar of the
      // overlap: 174 s (the exit, see outStart) + 6 s.
      final mainCalls = fx.calls
          .where(
            (c) =>
                c.kind == MixFxCallKind.automate &&
                c.playerId == 'main' &&
                c.atMs != null,
          )
          .toList();
      expect(mainCalls.map((c) => c.atMs), [180000.0, 180000.0]);
      final mainSteps = [for (final c in mainCalls) ...c.steps];
      expect(
        mainSteps.singleWhere((e) => e.param == FxParam.bassDb),
        const FxStep(FxParam.bassDb, -40, rampMs: 100, shape: FxShape.sCurve),
      );
      expect(
        mainSteps.singleWhere((e) => e.param == FxParam.lowCutHz),
        const FxStep(FxParam.lowCutHz, 1200, rampMs: 6000, shape: FxShape.exp),
      );
      expect(
        mainSteps.singleWhere((e) => e.param == FxParam.gain),
        const FxStep(FxParam.gain, 0, rampMs: 6000, shape: FxShape.sCurve),
      );
      // Nothing more is sent while the mix runs: the native side plays it all.
      // (The one shift the deck gets when it starts is not a batch.)
      int sentBatches() =>
          fx.calls.where((c) => c.kind != MixFxCallKind.shift).length;
      final sent = sentBatches();
      at(outStart);
      await pump();
      at(outStart + 3000);
      await pump();
      at(outStart + 5000);
      await pump();
      expect(sentBatches(), sent);
    },
  );

  test(
    'hand-off advances the index once and continues from the deck',
    () async {
      await start();
      at(1000);
      await pump();
      at(outStart);
      await pump();
      final sources = main.setSourceCalls;
      decks.single.pos = const Duration(milliseconds: mix);
      at(outStart + mix);
      await pump();
      at(outStart + mix + 50); // another tick must not advance again
      await pump();
      expect(service.snapshot.index, 1);
      expect(main.setSourceCalls, sources + 1);
      expect(main.seeks.last, const Duration(milliseconds: mix + 80));
      expect(main.speedValue, 1.0);
      // The main player takes the deck's fx state instantly, silent.
      final handoff = fx.calls.lastWhere(
        (c) => !c.isReset && c.playerId == 'main' && c.steps.length == 5,
      );
      expect(handoff.steps.every((e) => e.rampMs == 0), isTrue);
      expect(handoff.steps.first.param, FxParam.gain);
      expect(handoff.steps.first.target, 0);
      expect(
        handoff.steps.firstWhere((e) => e.param == FxParam.bassDb).target,
        0,
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(decks.single.released, isTrue);
      // Cross-in on the fx gain, then neutral over two bars of the song.
      expect(
        fx.steps('main').last,
        const FxStep(FxParam.gain, 1, rampMs: AutoMix.handoffFadeMs),
      );
      at(mix + 500);
      await pump();
      expect(fx.resets('main').last.rampMs, 8 * 500);
      expect(main.volume, closeTo(1.0, 1e-6));
      expect(service.snapshot.mixing, isFalse);
    },
  );

  test('a user Next during the overlap hands over to the incoming song, '
      'it does not restart it', () async {
    await start();
    at(1000);
    await pump();
    at(outStart);
    await pump();
    decks.single.pos = const Duration(milliseconds: 8000);
    at(outStart + 8000);
    await pump();
    fx.clear();
    await service.next();
    await pump();
    expect(service.snapshot.index, 1);
    // The incoming song is already audible from the deck: the main player
    // picks it up at the deck's position (8 s plus the hand-off allowance),
    // not at 0:00.
    expect(main.seeks.last.inMilliseconds, 8000 + 80);
    // No cancel: the deck is not faded out and the outgoing song is not
    // ramped back in.
    expect(fx.resets('main'), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(decks.single.released, isTrue);
    expect(main.volume, closeTo(1.0, 1e-6));
    expect(service.snapshot.mixing, isFalse);
  });

  test(
    'pause mid-mix pauses the deck, play resumes it, seek cancels',
    () async {
      await start();
      at(1000);
      await pump();
      at(outStart);
      await pump();
      decks.single.pos = const Duration(milliseconds: 4000);
      at(outStart + 4000);
      await pump();
      await service.pause();
      expect(decks.single.paused, isTrue);
      expect(decks.single.released, isFalse);
      expect(service.snapshot.mixing, isTrue);
      await service.play();
      await pump();
      expect(decks.single.paused, isFalse);
      expect(service.snapshot.mixing, isTrue);
      await service.seek(const Duration(seconds: 5));
      expect(service.snapshot.mixing, isFalse);
      expect(fx.resets('main').last.rampMs, 150);
      // A seek keeps the same song: a plain ramp back to neutral.
      expect(fx.resets('main').last.atNextTrack, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(decks.single.released, isTrue);
      expect(main.volume, closeTo(1.0, 1e-6));
    },
  );

  test('pausing while the deck waits keeps it ready', () async {
    await start();
    at(1000);
    await pump();
    await service.pause();
    expect(decks.single.released, isFalse);
    await service.play();
    at(outStart);
    await pump();
    expect(decks.single.played, isTrue);
  });

  test('a dead deck gives the outgoing song its volume back', () async {
    await start();
    at(1000);
    await pump();
    at(outStart);
    await pump();
    decks.single.pos = const Duration(milliseconds: 6000);
    at(outStart + 6000); // mid-overlap (the overlap is 12 s)
    await pump();
    fx.clear();
    decks.single.isFailed = true;
    at(outStart + 6050);
    await pump();
    expect(decks.single.released, isTrue); // dead: released at once
    expect(service.snapshot.mixing, isFalse);
    expect(service.snapshot.index, 0);
    // The outgoing song's effects ease back to neutral over 400 ms.
    expect(fx.resets('main').single.rampMs, 400);
    expect(fx.steps('deck'), isEmpty);
    // And it does not try again for this song.
    at(outStart + 10000);
    await pump();
    expect(decks, hasLength(1));
  });

  test('switching away from AutoMix cancels a waiting deck', () async {
    await start();
    at(1000);
    await pump();
    await FadePrefs.set(FadeLength.s4);
    at(outStart);
    await pump();
    expect(decks.single.released, isTrue);
    expect(decks.single.played, isFalse);
    expect(service.snapshot.mixing, isFalse);
  });

  test('queue edits that change the next song cancel, others keep', () async {
    await start();
    at(1000);
    await pump();
    service.addAllToQueue([]); // nothing added: the plan stays
    expect(decks.single.released, isFalse);
    service.removeFromQueue(2); // a later song goes: next is unchanged
    expect(decks.single.released, isFalse);
    service.playNext(track('1_5')); // a new next song
    expect(decks.single.released, isTrue);
  });

  test(
    'the speed is back to the user speed after cancel and hand-off',
    () async {
      djPhrases = const [];
      await start();
      await service.setSpeed(1.25);
      at(1000);
      await pump();
      at(outStart);
      await pump();
      // The deck plays at plan speed * the user's speed.
      expect(decks.single.speed0, closeTo(1.25, 1e-9));
      await service.next();
      await pump();
      expect(main.speedValue, closeTo(1.25, 1e-9));
    },
  );

  test('deck speed nudges glide: no jumps, bounded', () async {
    await start();
    at(1000);
    await pump();
    at(outStart);
    await pump();
    decks.single.pos = const Duration(milliseconds: 100); // fell behind
    for (var i = 1; i <= 40; i++) {
      at(outStart + 500 + i * 50);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await pump();
    final speeds = decks.single.speeds;
    expect(speeds, isNotEmpty);
    var prev = 1.0;
    for (final v in speeds) {
      expect(
        (v - prev).abs(),
        lessThanOrEqualTo(AutoMix.nudgeSlewPerTick + 1e-9),
      );
      expect(v, lessThanOrEqualTo(1 + AutoMix.maxNudge + 1e-9));
      expect(v, greaterThanOrEqualTo(1.0)); // behind -> speed up only
      prev = v;
    }
  });

  test('a slow seek on hand-off is corrected once, silently', () async {
    await start();
    main.seekDelay = const Duration(milliseconds: 250);
    at(1000);
    await pump();
    at(outStart);
    await pump();
    decks.single.pos = const Duration(milliseconds: mix);
    at(outStart + mix);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(main.seeks.length, 2);
    expect(main.seeks.last.inMilliseconds, greaterThan(mix + 80));
  });

  test(
    'normalization: the deck gets the incoming gain, no step at hand-off',
    () async {
      await start();
      service.gainResolver = (t) async => t.id == '1_2' ? -6.0 : -3.0;
      await service.setNormalize(true);
      at(1000);
      await pump();
      at(outStart);
      await pump();
      final g = 1 / 1.9952623149688795; // -6 dB
      decks.single.pos = const Duration(milliseconds: mix);
      at(outStart + mix);
      await pump();
      // The deck peaked at the incoming song's own gain (not 1.0).
      expect(
        decks.single.volumes.reduce((a, b) => a > b ? a : b),
        closeTo(g, 0.01),
      );
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(main.volume, closeTo(g, 0.01));
    },
  );

  test(
    'a louder incoming song keeps its trim: no dip and lift after the swap',
    () async {
      await start();
      inLoud = -10; // 4 dB louder than the outgoing song: trimmed by 4 dB
      fx.clockFn = (ids) => {
        'deck': (posMs: mix + 100.0, playing: true, fx: true),
        'main': (posMs: mix + 100.0, playing: true, fx: true),
      };
      at(1000);
      await pump();
      at(outStart);
      await pump();
      final trim = 1 / 1.5848931924611136; // -4 dB
      expect(decks.single.volumes.last, closeTo(trim, 1e-6));
      decks.single.pos = const Duration(milliseconds: mix);
      at(outStart + mix);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      // The main player takes the deck's level, and the swap is a pure
      // fx-gain fade between two copies at the same player volume.
      expect(main.volume, closeTo(decks.single.volumes.last, 1e-9));
      expect(main.volume, closeTo(trim, 1e-6));
      // Long after the swap the level has not moved (no ease back up).
      for (final t in [500, 5000, 15000, 40000]) {
        at(t);
        await pump();
        expect(main.volume, closeTo(trim, 1e-6), reason: 'at $t ms');
      }
    },
  );

  test('the main fx gain at the swap is the deck gain it replaces', () async {
    await start();
    fx.clockFn = (ids) => {
      'deck': (posMs: mix + 100.0, playing: true, fx: true),
      'main': (posMs: mix + 100.0, playing: true, fx: true),
    };
    at(1000);
    await pump();
    at(outStart);
    await pump();
    decks.single.pos = const Duration(milliseconds: mix);
    at(outStart + mix);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final swapIn = fx
        .steps('main')
        .lastWhere((e) => e.param == FxParam.gain && e.rampMs > 0);
    final swapOut = fx
        .steps('deck')
        .lastWhere((e) => e.param == FxParam.gain && e.rampMs > 0);
    // Main starts at 0 (set silent at the hand-off) and ends where the deck's
    // timeline ended; the deck goes from there to 0 over the same time, both
    // linear: the amplitudes of the two copies sum to a constant.
    expect(swapIn.target, 1.0);
    expect(swapOut.target, 0.0);
    expect(swapIn.rampMs, swapOut.rampMs);
    expect(swapIn.shape, FxShape.linear);
    expect(swapOut.shape, FxShape.linear);
  });

  test('every mix leaves a plan summary in the diagnostics log', () async {
    await start();
    at(1000);
    await pump();
    final lines = Diagnostics.lines.where((l) => l.contains('automix ready'));
    expect(lines, isNotEmpty);
    final line = lines.last;
    for (final part in [
      'style=smooth',
      'exit=',
      'bpm',
      'key',
      'score=',
      'bars',
    ]) {
      expect(line, contains(part));
    }
  });

  test('an exit point inside the next tick starts on a timer', () async {
    await start();
    at(1000);
    await pump();
    // 30 ms before the start point (deckStartOut - lead): between two ticks.
    at(outStart - AutoMix.deckPreStartMs - AutoMix.deckStartLeadMs - 30);
    await Future<void>.delayed(const Duration(milliseconds: 8));
    expect(decks.single.played, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(decks.single.played, isTrue);
    expect(service.snapshot.mixing, isTrue);
  });

  test(
    'ticks that arrive too late skip the mix and keep the crossfade',
    () async {
      await start();
      at(1000);
      await pump();
      at(outStart + 1500); // e.g. a throttled background isolate
      await pump();
      expect(decks.single.played, isFalse);
      expect(decks.single.released, isTrue);
      expect(service.snapshot.mixing, isFalse);
      expect(main.volume, closeTo(1.0, 1e-6));
    },
  );

  test('seek while the deck waits releases it', () async {
    await start();
    at(1000);
    await pump();
    await service.seek(const Duration(seconds: 5));
    expect(decks.single.released, isTrue);
  });

  test('without analysis it falls back to the 4 s crossfade', () async {
    await start(withAnalysis: false);
    at(1000);
    await pump();
    expect(decks, isEmpty);
    at(198000); // 2 s before the end of a 200 s track
    await pump();
    expect(main.volume, closeTo(0.5, 1e-6));
    expect(service.snapshot.mixing, isFalse);
  });

  test('repeat-one never mixes', () async {
    await start();
    service.cycleRepeat();
    service.cycleRepeat(); // off -> all -> one
    at(1000);
    await pump();
    expect(decks, isEmpty);
  });

  test('DJ style: mid-to-mid, enters before the strong phrase', () async {
    djPhrases = [
      for (var i = 0; i < 12; i++)
        (startMs: i * 16000, energy: i < 8 ? 0.7 : 0.3),
    ];
    addTearDown(() => djPhrases = const []);
    final plan = planTransition(analysis(), analysis(), style: MixStyle.dj)!;
    expect(plan.midSong, isTrue);
    expect(plan.type, TransitionType.bassSwap);
    expect(plan.outStartMs, inInclusiveRange(80000, 150000));
    await start(style: MixStyle.dj);
    at(1000);
    await pump();
    expect(decks, hasLength(1));
    expect(decks.single.at, Duration(milliseconds: plan.inStartMs));
    at(plan.outStartMs - 1000);
    await pump();
    expect(decks.single.played, isFalse);
    at(plan.outStartMs);
    await pump();
    expect(decks.single.played, isTrue);
    decks.single.pos = Duration(milliseconds: plan.mixMs);
    at(plan.outStartMs + plan.mixMs);
    await pump();
    expect(service.snapshot.index, 1);
    expect(plan.outStartMs + plan.mixMs, lessThan(200000 - 20000));
  });

  test('filter + echo: the echo sweep is scheduled, echoMs first', () async {
    await start();
    inBpm = 100; // cannot be beat-mixed: an 8 s blend, exit at 178 s
    const echoOut = 178000;
    at(1000);
    await pump();
    expect(
      Diagnostics.lines.where((l) => l.contains('type=filterEcho')),
      isNotEmpty,
    );
    // Initial deck state: band-limited and quiet, sent at once.
    final opening = fx.calls.firstWhere(
      (c) =>
          c.kind == MixFxCallKind.automate &&
          c.playerId == 'deck' &&
          c.atMs == null,
    );
    expect(opening.steps.map((e) => e.param), [
      FxParam.highCutHz,
      FxParam.gain,
    ]);
    // The echo starts two bars (4 s) before the exit, scheduled with the rest.
    final pre = echoOut - 4000;
    final main = fx.calls
        .where(
          (c) =>
              c.kind == MixFxCallKind.automate &&
              c.playerId == 'main' &&
              c.atMs != null,
        )
        .toList();
    expect(main.map((c) => c.atMs), [pre.toDouble(), echoOut.toDouble()]);
    final echo = main.first.steps;
    expect(echo.map((e) => e.param), [
      FxParam.echoMs,
      FxParam.lowCutHz,
      FxParam.echoWet,
    ]);
    expect(echo.first.target, 500); // one beat
    expect(echo[1].target, 800);
    expect(echo[2].target, 0.45);
    expect(
      main.last.steps.single,
      const FxStep(FxParam.gain, 0, rampMs: 4000, shape: FxShape.eqOut),
    );
    // Nothing is sent tick by tick during the pre-roll.
    final sent = fx.calls.length;
    at(pre - 1000);
    await pump();
    at(pre);
    await pump();
    expect(fx.calls.length, sent);
    expect(decks.single.played, isFalse);
    at(echoOut);
    await pump();
    expect(decks.single.played, isTrue);
    expect(
      fx.steps('deck').where((e) => e.param == FxParam.highCutHz).last.target,
      20000,
    );
    expect(decks.single.speed0, 1.0);
    // A seek mid-mix resets the main player's sweep.
    await service.seek(const Duration(seconds: 3));
    expect(fx.resets('main'), isNotEmpty);
  });

  test('the quick cut is used at most once in three mixes', () async {
    djPhrases = [
      for (var i = 0; i < 12; i++) (startMs: i * 16000, energy: 0.95),
    ];
    addTearDown(() => djPhrases = const []);
    await start(style: MixStyle.dj);
    at(1000);
    await pump();
    String lastType() => RegExp(r'type=(\w+)')
        .firstMatch(
          Diagnostics.lines.lastWhere((l) => l.contains('automix ready')),
        )!
        .group(1)!;
    expect(lastType(), 'quickCut');
    final plan = planTransition(
      analysis(),
      analysis(),
      style: MixStyle.dj,
      allowQuickCut: true,
    )!;
    expect(plan.mixMs, 4000); // two bars
    at(plan.outStartMs);
    await pump();
    decks.single.pos = Duration(milliseconds: plan.mixMs);
    at(plan.outStartMs + plan.mixMs);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(service.snapshot.index, 1);
    at(1000);
    await pump();
    expect(decks, hasLength(2));
    expect(lastType(), isNot('quickCut'));
  });

  test('AM-07: an entry near the song start still starts the deck 900 ms '
      'early, with a silent lead shift', () async {
    inIntroMs = 100;
    addTearDown(() => inIntroMs = 8000);
    final plan = planTransition(
      analysis(),
      analysis(intro: 100),
      style: MixStyle.smooth,
      allowQuickCut: true,
    )!;
    final lead = AutoMix.deckPreStartMs * plan.speed - plan.inStartMs;
    expect(lead, greaterThan(0), reason: 'the case this test is about');
    await start();
    at(1000);
    await pump();
    expect(decks.single.at, Duration.zero);
    // The deck is started on its pre-start, not later.
    at(plan.outStartMs - AutoMix.deckPreStartMs - AutoMix.deckStartLeadMs);
    await pump();
    expect(decks.single.played, isTrue);
    // ...and first delayed by the silent lead, so the entry lands on time.
    final shifts = fx.calls.where(
      (c) => c.kind == MixFxCallKind.shift && c.playerId == 'deck',
    );
    expect(shifts, hasLength(1));
    expect(shifts.single.value, closeTo(lead, 1e-6));
  });

  test('AM-08: a late deck start is shifted to the plan, not behind', () async {
    djPhrases = [
      for (var i = 0; i < 12; i++)
        (startMs: i * 16000, energy: i == 3 ? 0.9 : 0.3),
    ];
    addTearDown(() => djPhrases = const []);
    final plan = planTransition(
      analysis(),
      analysis(),
      style: MixStyle.dj,
      allowQuickCut: true,
    )!;
    expect(plan.inStartMs, greaterThan(AutoMix.deckPreStartMs));
    await start(style: MixStyle.dj);
    at(1000);
    await pump();
    // Its planned start is deckStartOut - 40; this tick is 60 ms later than
    // that, so the deck (which sits at its pre-start) must drop 60 ms.
    final deckStartOut = plan.outStartMs - AutoMix.deckPreStartMs;
    at(deckStartOut - AutoMix.deckStartLeadMs + 60);
    await pump();
    expect(decks.single.played, isTrue);
    final shifts = fx.calls.where(
      (c) => c.kind == MixFxCallKind.shift && c.playerId == 'deck',
    );
    expect(shifts, hasLength(1));
    expect(shifts.single.value, closeTo(-60, 1e-6));
  });

  test('AM-08: an on-time deck start is not shifted', () async {
    djPhrases = [
      for (var i = 0; i < 12; i++)
        (startMs: i * 16000, energy: i == 3 ? 0.9 : 0.3),
    ];
    addTearDown(() => djPhrases = const []);
    final plan = planTransition(
      analysis(),
      analysis(),
      style: MixStyle.dj,
      allowQuickCut: true,
    )!;
    expect(plan.inStartMs, greaterThan(AutoMix.deckPreStartMs));
    await start(style: MixStyle.dj);
    at(1000);
    await pump();
    at(plan.outStartMs - AutoMix.deckPreStartMs - AutoMix.deckStartLeadMs);
    await pump();
    expect(decks.single.played, isTrue);
    expect(
      fx.calls.where(
        (c) => c.kind == MixFxCallKind.shift && c.playerId == 'deck',
      ),
      isEmpty,
    );
  });

  test('the deck starts deckPreStartMs before its entry, silent', () async {
    djPhrases = [
      for (var i = 0; i < 12; i++)
        (startMs: i * 16000, energy: i == 3 ? 0.9 : 0.3),
    ];
    addTearDown(() => djPhrases = const []);
    final plan = planTransition(
      analysis(),
      analysis(),
      style: MixStyle.dj,
      allowQuickCut: true,
    )!;
    expect(plan.inStartMs, greaterThan(AutoMix.deckPreStartMs));
    await start(style: MixStyle.dj);
    at(1000);
    await pump();
    // Prepared at its entry minus the pre-start (the speed is 1 here).
    expect(
      decks.single.at,
      Duration(milliseconds: plan.inStartMs - AutoMix.deckPreStartMs),
    );
    final opening = fx.calls.firstWhere(
      (c) =>
          c.kind == MixFxCallKind.automate &&
          c.playerId == 'deck' &&
          c.atMs == null,
    );
    expect(opening.steps.first, const FxStep(FxParam.gain, 0));
    // Started before the exit point, but not earlier than the pre-start.
    at(plan.outStartMs - 1000);
    await pump();
    expect(decks.single.played, isFalse);
    at(plan.outStartMs - AutoMix.deckPreStartMs + 100);
    await pump();
    expect(decks.single.played, isTrue);
  });

  test(
    'DJ quick cut: the riser runs one bar before the cut, the impact on it',
    () async {
      djPhrases = [
        for (var i = 0; i < 12; i++) (startMs: i * 16000, energy: 0.95),
      ];
      addTearDown(() => djPhrases = const []);
      final plan = planTransition(
        analysis(),
        analysis(),
        style: MixStyle.dj,
        allowQuickCut: true,
      )!;
      expect(plan.type, TransitionType.quickCut);
      await start(style: MixStyle.dj);
      at(1000);
      await pump();
      final cut = plan.outStartMs.toDouble();
      expect(
        [
          for (final c in fx.calls)
            if (c.kind == MixFxCallKind.sfx) (c.sfxKind, c.atMs, c.lengthMs),
        ],
        [(SfxKind.riser, cut - 2000, 2000), (SfxKind.impact, cut, 1800)],
      );
    },
  );

  test(
    'the silent deck is aligned to the main player before its entry',
    () async {
      djPhrases = [
        for (var i = 0; i < 12; i++)
          (startMs: i * 16000, energy: i == 3 ? 0.9 : 0.3),
      ];
      addTearDown(() => djPhrases = const []);
      final plan = planTransition(
        analysis(),
        analysis(),
        style: MixStyle.dj,
        allowQuickCut: true,
      )!;
      await start(style: MixStyle.dj);
      // The main player is 800 ms before the exit; the deck is 25 ms late.
      final mainPos = plan.outStartMs - 800.0;
      final deckPos =
          plan.inStartMs + (mainPos - plan.outStartMs) * plan.speed + 25;
      fx.clockFn = (ids) => {
        'main': (posMs: mainPos, playing: true, fx: true),
        'deck': (posMs: deckPos, playing: true, fx: true),
      };
      at(1000);
      await pump();
      at(plan.outStartMs - 800);
      await pump();
      expect(decks.single.played, isTrue);
      // The first alignment round, 250 ms after the start, moves the deck.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final shifts = fx.ofKind(MixFxCallKind.shift, 'deck');
      // The tick is 140 ms past the start point: the deck first drops that.
      expect(shifts.first.value, closeTo(-140, 1e-6));
      expect(shifts.last.value, closeTo(25, 1e-6));
    },
  );

  test('Let AutoMix choose queues and tags its pick', () async {
    final pick = track('1_9');
    var asked = 0;
    final picker = NextTrackPicker(
      source: () async {
        asked++;
        return [
          (pick, analysis()),
          (track('1_8'), analysis(bpm: 150)),
          (track('1_7'), analysis(bpm: 90)),
        ];
      },
    );
    await start(picker: picker);
    await FadePrefs.setNextSong(NextSongMode.autoMixChoose);
    at(1000);
    await pump();
    expect(asked, 1);
    expect(service.snapshot.nextTrack!.id, '1_9');
    expect(service.snapshot.autoMixPicks, {'1_9'});
    expect(decks.single.track!.id, '1_9');
    at(2000); // one pick per song
    await pump();
    expect(asked, 1);
  });

  group('hand-off is seamless', () {
    Future<void> toHandoff() async {
      at(1000);
      await pump();
      at(outStart);
      await pump();
      decks.single.pos = const Duration(milliseconds: mix);
      at(outStart + mix);
    }

    test(
      'main seeks to the deck\'s heard position, not its estimate',
      () async {
        await start();
        // The native clock says the deck is 1234 ms past its estimate.
        const heard = mix + 1234.0;
        fx.clockFn = (ids) => {
          'deck': (posMs: heard, playing: true, fx: true),
          'main': (posMs: heard, playing: true, fx: true),
        };
        await toHandoff();
        await pump();
        expect(main.seeks.last.inMilliseconds, heard.round() + 80);
        expect(fx.resets('main').where((c) => c.atNextTrack), isEmpty);
      },
    );

    test('the swap waits until the main player is lined up', () async {
      await start();
      var deckPos = mix + 500.0;
      // The main player starts 400 ms behind; only the shift fixes it.
      fx.clockFn = (ids) {
        final shifted = fx
            .ofKind(MixFxCallKind.shift, 'main')
            .fold<double>(0, (a, c) => a + c.value);
        deckPos += 20;
        return {
          'deck': (posMs: deckPos, playing: true, fx: true),
          'main': (posMs: deckPos - 400 - shifted, playing: true, fx: true),
        };
      };
      await toHandoff();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      final shifts = fx.ofKind(MixFxCallKind.shift, 'main');
      expect(shifts, isNotEmpty);
      expect(shifts.first.value, closeTo(-400, 30));
      // The deck fades out only after the correction.
      final iShift = fx.calls.indexWhere(
        (c) => c.kind == MixFxCallKind.shift && c.playerId == 'main',
      );
      final iFade = fx.calls.indexWhere(
        (c) =>
            c.kind == MixFxCallKind.automate &&
            c.playerId == 'deck' &&
            c.steps.any(
              (e) =>
                  e.param == FxParam.gain && e.rampMs == AutoMix.handoffFadeMs,
            ),
      );
      expect(iFade, greaterThan(iShift));
      expect(decks.single.released, isTrue);
    });

    test(
      'the speed and level are held until the deck has handed over',
      () async {
        await start();
        fx.clockFn = (ids) => {
          'deck': (posMs: mix + 100.0, playing: true, fx: true),
          'main': (posMs: mix + 100.0, playing: true, fx: true),
        };
        await toHandoff();
        await pump();
        final speedsAtHandoff = main.speeds.length;
        // Ticks right after the hand-off, before the swap: no speed change.
        at(mix + 200);
        await pump();
        at(mix + 400);
        await pump();
        expect(main.speeds.length, speedsAtHandoff);
        expect(main.volume, closeTo(1.0, 1e-6));
      },
    );

    test('while the main player takes over the UI follows the deck', () async {
      await start();
      await toHandoff();
      await pump();
      // Never the outgoing song's position or length.
      final snap = service.snapshot;
      expect(snap.index, 1);
      expect(snap.position.inMilliseconds, lessThan(outStart));
    });
  });

  group('AM-01 / AM-02', () {
    Future<void> toHandoffNow() async {
      at(1000);
      await pump();
      at(outStart);
      await pump();
      decks.single.pos = const Duration(milliseconds: mix);
      at(outStart + mix);
    }

    test(
      'AM-02: a pause from outside during the hand-off holds the deck',
      () async {
        await start();
        fx.clockFn = (ids) => {
          'deck': (posMs: mix + 100.0, playing: true, fx: true),
          'main': (posMs: mix + 100.0, playing: true, fx: true),
        };
        await toHandoffNow();
        await pump();
        // Headphones unplugged (or a call) while the deck is still playing.
        main.pause();
        main.playingCtrl.add(false);
        await pump();
        expect(decks.single.paused, isTrue);
        // Held for longer than the cross-in's 3 s timeout: no crossfade into
        // the paused main player, the deck is still there.
        await Future<void>.delayed(const Duration(milliseconds: 3500));
        expect(decks.single.released, isFalse);
        // Playback resumes: the hand-off carries on and the deck is released.
        await main.play();
        main.playingCtrl.add(true);
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(decks.single.paused, isFalse);
        expect(decks.single.released, isTrue);
      },
    );

    test('AM-01: the speed eases back to the user speed while the next song is '
        'prepared', () async {
      await start();
      // The next song is at 114 BPM: the deck and then the main player run
      // at a speed other than 1 for the mix.
      inBpm = 114;
      await toHandoffNow();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(main.speeds.any((v) => (v - 1).abs() > 0.01), isTrue);
      // The new song plays on: its first tick starts the preparation of the
      // third song, which then holds the session while the ramp runs.
      final base = main.positionValue.inMilliseconds;
      at(base + 100);
      await pump();
      at(base + 60000);
      await pump();
      expect(main.speedValue, closeTo(1.0, 1e-6));
    });
  });

  group('AM-15 to AM-19', () {
    Future<void> toHandoffNow() async {
      at(1000);
      await pump();
      at(outStart);
      await pump();
      decks.single.pos = const Duration(milliseconds: mix);
      at(outStart + mix);
    }

    test(
      'AM-15: a streamed song that is on disk now still AutoMixes out',
      () async {
        await start(
          streamed: {'1_1'},
          library: {
            for (final id in ['1_1', '1_2', '1_3']) id: track(id),
          },
        );
        at(1000);
        await pump();
        expect(decks, hasLength(1));
        expect(decks.single.track!.id, '1_2');
      },
    );

    test(
      'AM-15: a streamed next song is looked up in the library too',
      () async {
        await start(
          streamed: {'1_2'},
          library: {
            for (final id in ['1_1', '1_2', '1_3']) id: track(id),
          },
        );
        at(1000);
        await pump();
        expect(decks, hasLength(1));
        expect(decks.single.track!.id, '1_2');
      },
    );

    test('AM-15: a streamed song that is not on disk does not mix', () async {
      await start(streamed: {'1_1'}, library: {});
      at(1000);
      await pump();
      expect(decks, isEmpty);
    });

    test(
      'AM-16: a stuck analysis lookup times out and AutoMix tries again',
      () async {
        PlayerService.mixLookupTimeout = const Duration(milliseconds: 50);
        lookupHangs = true;
        await start();
        at(1000);
        await pump();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(decks, isEmpty);
        // The lookup answers now; the next attempt (5 s later) mixes.
        lookupHangs = false;
        await Future<void>.delayed(const Duration(milliseconds: 5100));
        at(1000);
        await pump();
        expect(decks, hasLength(1));
      },
    );

    test(
      'AM-16: a stuck deck load is dropped and AutoMix runs again later',
      () async {
        PlayerService.mixDeckTimeout = const Duration(milliseconds: 50);
        prepareGate = Completer<void>(); // never completes: a stuck load
        await start();
        at(1000);
        await pump();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(decks.single.released, isTrue);
        expect(decks.single.played, isFalse);
        // Not latched: the next song gets its own attempt.
        prepareGate = null;
        await service.next();
        await pump();
        at(1000);
        await pump();
        expect(decks, hasLength(2));
        expect(decks.last.track!.id, '1_3');
      },
    );

    test(
      'AM-17: a cancel during the deck load does not give up the song',
      () async {
        prepareGate = Completer<void>();
        await start();
        at(1000);
        await pump();
        expect(decks, hasLength(1));
        // Switching the setting away cancels the waiting deck.
        await FadePrefs.set(FadeLength.s4);
        at(1100);
        await pump();
        expect(decks.single.released, isTrue);
        // The load then fails, as a released deck does.
        prepareGate!.completeError(StateError('released'));
        prepareGate = null;
        await pump();
        // Back on AutoMix: the same song is still tried.
        await FadePrefs.set(FadeLength.automix);
        await Future<void>.delayed(const Duration(milliseconds: 5100));
        at(1000);
        await pump();
        expect(decks, hasLength(2));
      },
    );

    test('AM-18: a deck that dies during the hand-off gives the main player '
        'its volume at once', () async {
      await start();
      fx.clockFn = (ids) => {
        'deck': (posMs: mix + 1000.0, playing: true, fx: true),
        'main': (posMs: mix + 600.0, playing: true, fx: true),
      };
      await toHandoffNow();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(decks.single.released, isFalse);
      fx.clear();
      decks.single.isFailed = true;
      // Well inside the 6 s alignment window.
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(decks.single.released, isTrue);
      expect(service.snapshot.mixing, isFalse);
      final up = fx
          .steps('main')
          .where((e) => e.param == FxParam.gain && e.rampMs == 150);
      expect(up, hasLength(1));
      expect(up.single.target, closeTo(1.0, 1e-6));
    });

    test(
      'AM-19: a hand-off far off is seeked once, not polled in a tight loop',
      () async {
        await start();
        var clockReads = 0;
        fx.clockFn = (ids) {
          clockReads++;
          return {
            'deck': (posMs: mix + 1000.0, playing: true, fx: true),
            // 12 s off: beyond what a shift can correct.
            'main': (posMs: mix + 1000.0 - 12000, playing: true, fx: true),
          };
        };
        await toHandoffNow();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        final readsBefore = clockReads;
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        // The hand-off seek, then one re-seek to the deck's heard position.
        expect(main.seeks, hasLength(2));
        expect(
          main.seeks.last.inMilliseconds,
          closeTo(mix + 1000 + AutoMix.handoffLatencyMs, 5),
        );
        // Paced: about one clock read per 100 ms, not a tight loop.
        expect(clockReads - readsBefore, lessThan(40));
      },
    );
  });
}
