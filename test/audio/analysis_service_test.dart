import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/audio/analysis_channel.dart';
import 'package:tg_music/audio/analysis_service.dart';
import 'package:tg_music/audio/track_analysis.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/track_analysis_dao.dart';

Track _track(int id, {String? path = '/music/x.mp3'}) => Track(
  id: Track.makeId(1, id),
  chatId: 1,
  messageId: id,
  fileId: id,
  remoteUniqueId: 'r$id',
  title: 'Song $id',
  duration: const Duration(minutes: 3),
  fileSize: 10,
  mimeType: 'audio/mpeg',
  fileName: 'f$id.mp3',
  localPath: path,
  dateAdded: DateTime(2024),
);

TrackAnalysis _analysis({
  int version = TrackAnalysis.currentVersion,
  double bpm = 120,
}) => TrackAnalysis(
  version: version,
  bpm: bpm,
  bpmConfidence: 0.8,
  beatMs: 500,
  firstBeatMs: 120,
  startMs: 100,
  endMs: 179000,
  introEndMs: 8000,
  outroStartMs: 165000,
  loudnessDb: -14.5,
  durationMs: 180000,
  phrases: const [AnalysisPhrase(100, 0.5), AnalysisPhrase(16100, 1)],
  keyIndex: 21,
  keyConfidence: 0.7,
);

class _FakeAnalyzer implements TrackAnalyzerApi {
  final calls = <String>[];
  int running = 0;
  int maxRunning = 0;
  bool fail = false;
  Completer<void>? gate;

  @override
  Future<TrackAnalysis?> analyze(String path) async {
    calls.add(path);
    running++;
    if (running > maxRunning) maxRunning = running;
    if (gate != null) await gate!.future;
    await Future<void>.delayed(Duration.zero);
    running--;
    return fail ? null : _analysis();
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late TrackAnalysisDao dao;
  late _FakeAnalyzer api;
  late AnalysisService service;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = TrackAnalysisDao(repo);
    api = _FakeAnalyzer();
    service = AnalysisService(
      analyzer: api,
      dao: dao,
      isLocal: (t) => t.localPath != null,
    );
  });
  tearDown(() => repo.close());

  test('json round trip', () {
    final a = _analysis();
    expect(TrackAnalysis.decode(a.encode()), a);
    expect(TrackAnalysis.decode(a.encode())!.phrases, hasLength(2));
    expect(a.camelot, '8A');
    expect(TrackAnalysis.fromJson({'bpm': 'x'}), isNull);
    expect(TrackAnalysis.decode('not json'), isNull);
  });

  test('dao put/get/replace', () async {
    expect(await dao.get('1_1'), isNull);
    await dao.put('1_1', _analysis());
    await dao.put('1_1', _analysis(bpm: 100));
    expect((await dao.get('1_1'))!.bpm, 100);
    expect(await dao.count(), 1);
  });

  test('analyzes once then serves from cache', () async {
    final t = _track(1);
    final a = await service.analysisFor(t);
    expect(a!.bpm, 120);
    expect(await service.analysisFor(t), a);
    expect(api.calls, hasLength(1));
    expect(await dao.get(t.id), isNotNull);
  });

  test('an old version is re-analyzed', () async {
    await dao.put('1_1', _analysis(version: 0));
    final a = await service.analysisFor(_track(1));
    expect(a!.version, TrackAnalysis.currentVersion);
    expect(api.calls, hasLength(1));
  });

  test('non-local tracks give null without analyzing', () async {
    expect(await service.analysisFor(_track(1, path: null)), isNull);
    service.prefetch([_track(2, path: null)]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(api.calls, isEmpty);
  });

  test(
    'AM-16: a stuck analysis times out as a failure, the queue moves on',
    () async {
      final svc = AnalysisService(
        analyzer: api,
        dao: dao,
        isLocal: (t) => t.localPath != null,
        analyzeTimeout: const Duration(milliseconds: 50),
      );
      api.gate = Completer<void>(); // never completed: a stuck decode
      expect(await svc.analysisFor(_track(1)), isNull);
      // Not retried for this app run, like any failure.
      expect(await svc.analysisFor(_track(1)), isNull);
      expect(api.calls, hasLength(1));
      // The next song is analysed normally.
      api.gate = null;
      expect(await svc.analysisFor(_track(2)), isNotNull);
    },
  );

  test('failure gives null and is not retried', () async {
    api.fail = true;
    expect(await service.analysisFor(_track(1)), isNull);
    expect(await service.analysisFor(_track(1)), isNull);
    expect(api.calls, hasLength(1));
  });

  test(
    'single flight, dedupe, and analysisFor jumps the prefetch queue',
    () async {
      api.gate = Completer<void>();
      service.prefetch([_track(1), _track(2), _track(3)]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final urgent = service.analysisFor(_track(3));
      final again = service.analysisFor(_track(3));
      api.gate!.complete();
      await Future.wait([urgent, again]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(api.maxRunning, 1);
      // Track 1 was already running; the urgent 3 went before 2.
      expect(api.calls.length, 3);
      expect(await dao.count(), 3);
    },
  );

  test(
    'background tick analyzes downloaded songs, analyzedLibrary lists them',
    () async {
      final all = [_track(1), _track(2), _track(3)];
      final svc = AnalysisService(
        analyzer: api,
        dao: dao,
        isLocal: (t) => t.localPath != null,
        tracksByIds: (ids) async => [
          for (final t in all)
            if (ids.contains(t.id)) t,
        ],
        downloadedTracks: () async => all,
      );
      expect(await svc.backgroundTick(batch: 2), 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(api.calls, hasLength(2));
      expect(
        (await svc.analyzedLibrary()).map((e) => e.$1.id),
        unorderedEquals(['1_1', '1_2']),
      );
      expect(await svc.backgroundTick(batch: 2), 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await svc.backgroundTick(), 0);
      expect(await svc.analyzedLibrary(), hasLength(3));
    },
  );

  test('analyzedIds lists only current versions, without the JSON', () async {
    await dao.put('1_1', _analysis());
    await dao.put('1_2', _analysis(version: 0));
    expect(await dao.analyzedIds(), {'1_1'});
  });

  test('generation changes on put and is stable on reads', () async {
    final g0 = await dao.generation();
    expect(await dao.generation(), g0);
    await dao.put('1_1', _analysis());
    final g1 = await dao.generation();
    expect(g1, isNot(g0));
    await dao.get('1_1');
    await dao.allCurrent();
    expect(await dao.generation(), g1);
  });

  test('analyzedLibrary sees rows added after a cached read', () async {
    final all = [_track(1), _track(2)];
    final svc = AnalysisService(
      analyzer: api,
      dao: dao,
      isLocal: (t) => t.localPath != null,
      tracksByIds: (ids) async => [
        for (final t in all)
          if (ids.contains(t.id)) t,
      ],
    );
    await dao.put('1_1', _analysis());
    expect(await svc.analyzedLibrary(), hasLength(1));
    expect(await svc.analyzedLibrary(), hasLength(1));
    await dao.put('1_2', _analysis(bpm: 90));
    final lib = await svc.analyzedLibrary();
    expect(lib, hasLength(2));
    expect(lib.firstWhere((e) => e.$1.id == '1_2').$2.bpm, 90);
  });
}
