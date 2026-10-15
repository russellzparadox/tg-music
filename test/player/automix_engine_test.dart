import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/automix.dart';
import 'package:tg_music/player/mix_deck.dart';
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

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (position != null) seeks.add(position);
  }

  @override
  Duration? get duration => const Duration(seconds: 200);
  @override
  String? get playerId => 'main';
}

class FakeDeck implements MixVoice {
  Track? track;
  Duration? at;
  double? speed0;
  bool played = false, released = false;
  Duration pos = Duration.zero;
  final List<double> volumes = [];
  final List<double> speeds = [];

  @override
  Future<void> prepare(Track t, Duration a, double s) async {
    track = t;
    at = a;
    speed0 = s;
    pos = a;
  }

  @override
  Future<void> play() async => played = true;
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

MixAnalysis analysis({num bpm = 120}) => MixAnalysis(
  phrases: djPhrases,
  bpm: bpm,
  bpmConfidence: 0.9,
  beatMs: 500,
  firstBeatMs: 0,
  startMs: 0,
  endMs: 200000,
  introEndMs: 8000,
  outroStartMs: 150000,
  loudnessDb: -14,
  durationMs: 200000,
);

Future<void> pump() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late File file;
  late MainPlayer main;
  late PlayerService service;
  late List<FakeDeck> decks;
  var created = false;

  setUpAll(() {
    file = File(
      '${Directory.systemTemp.path}/tg_automix_${DateTime.now().microsecondsSinceEpoch}.mp3',
    )..writeAsBytesSync(List<int>.filled(64, 0));
  });
  tearDownAll(() {
    if (file.existsSync()) file.deleteSync();
  });

  Track track(String id) => Track(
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
    localPath: file.path,
    dateAdded: DateTime(2024),
  );

  Future<void> start({
    bool withAnalysis = true,
    MixStyle style = MixStyle.smooth,
    NextTrackPicker? picker,
  }) async {
    created = true;
    SharedPreferences.setMockInitialValues({});
    await FadePrefs.set(FadeLength.automix);
    await FadePrefs.setMixStyle(style);
    await FadePrefs.setNextSong(NextSongMode.followQueue);
    FadePrefs.fallbackSeconds = 4;
    main = MainPlayer();
    decks = [];
    service = PlayerService(
      FakeDownloads(),
      FakeRepo(),
      player: main,
      mixDeckFactory: () {
        final d = FakeDeck();
        decks.add(d);
        return d;
      },
      analysisLookup: (t) async => withAnalysis ? analysis() : null,
      nextTrackPicker: picker,
    );
    await service.playQueue([track('1_1'), track('1_2'), track('1_3')]);
    main.volumes.clear();
  }

  tearDown(() async {
    if (created) await service.dispose();
    created = false;
  });

  void at(int ms) => main.positions.add(Duration(milliseconds: ms));

  // The smooth plan for the analysis above: mix 16 s, exit at 150 s.
  const outStart = 150000, mix = 16000;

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

  test('volumes follow the equal-power curves', () async {
    await start();
    at(1000);
    await pump();
    at(outStart);
    await pump();
    double mainAt(int into) => main.volume;
    // Hold phase: outgoing at full volume, deck rising.
    decks.single.pos = Duration(milliseconds: 2000);
    at(outStart + 2000);
    await pump();
    expect(main.volume, closeTo(1.0, 1e-6));
    expect(decks.single.volumes.last, closeTo(mixInVolume(0.125), 0.01));
    decks.single.pos = Duration(milliseconds: 8000);
    at(outStart + 8000);
    await pump();
    expect(main.volume, closeTo(mixOutVolume(0.5), 1e-6));
    expect(decks.single.volumes.last, closeTo(mixInVolume(0.5), 0.01));
    mainAt(0);
  });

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
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(decks.single.released, isTrue);
      expect(main.volume, closeTo(1.0, 1e-6));
      expect(service.snapshot.mixing, isFalse);
    },
  );

  test('a user skip cancels the mix and restores volume', () async {
    await start();
    at(1000);
    await pump();
    at(outStart);
    await pump();
    decks.single.pos = const Duration(milliseconds: 8000);
    at(outStart + 8000);
    await pump();
    expect(main.volume, lessThan(1.0));
    await service.next();
    await pump();
    expect(decks.single.released, isTrue);
    expect(service.snapshot.index, 1);
    expect(main.volume, closeTo(1.0, 1e-6));
    expect(service.snapshot.mixing, isFalse);
  });

  test('pause and seek cancel a running mix', () async {
    await start();
    at(1000);
    await pump();
    at(outStart);
    await pump();
    await service.pause();
    expect(decks.single.released, isTrue);
    expect(service.snapshot.mixing, isFalse);
  });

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

  test('DJ style: mid-song exit hands off before the song ends', () async {
    djPhrases = [
      for (var i = 0; i < 12; i++)
        (startMs: i * 16000, energy: i < 8 ? 0.9 : 0.3),
    ];
    addTearDown(() => djPhrases = const []);
    await start(style: MixStyle.dj);
    at(1000);
    await pump();
    expect(decks, hasLength(1));
    const exit = 96000,
        djMix = 8000; // 45 % of the song, before the 150 s outro
    at(exit - 1000);
    await pump();
    expect(decks.single.played, isFalse);
    at(exit);
    await pump();
    expect(decks.single.played, isTrue);
    decks.single.pos = const Duration(milliseconds: djMix);
    at(exit + djMix);
    await pump();
    expect(service.snapshot.index, 1);
  });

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
    expect(service.snapshot.queue[1].id, '1_9');
    expect(service.snapshot.autoMixPicks, {'1_9'});
    expect(decks.single.track!.id, '1_9');
    at(2000); // one pick per song
    await pump();
    expect(asked, 1);
  });
}
