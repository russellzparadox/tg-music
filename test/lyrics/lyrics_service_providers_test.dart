import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/lyrics_dao.dart';
import 'package:tg_music/lyrics/lyrics_provider.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/lyrics/lyrics_settings.dart';

import 'lyrics_fixtures.dart';

/// Scripted provider: returns [result], null, or throws when [down].
class _Fake extends LyricsProvider {
  _Fake(this.id, {this.result, this.down = false});

  @override
  final String id;
  final LyricsResult? result;
  final bool down;
  int calls = 0;

  @override
  String get displayName => 'Fake $id';

  @override
  bool get returnsSynced => true;

  @override
  Future<LyricsResult?> fetch(Track track,
      {Duration timeout = const Duration(seconds: 10)}) async {
    calls++;
    if (down) throw const ProviderUnavailableException('blocked');
    return result;
  }
}

const _synced = LyricsResult(synced: '[00:01.00]sync\n[00:02.00]ed');
const _plain = LyricsResult(plain: 'just words');

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late LyricsDao dao;
  var settings = LyricsSettings.defaults;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = LyricsDao(repo);
    settings = LyricsSettings(order: ['a', 'b', 'c']);
  });
  tearDown(() => repo.close());

  LyricsService svc(List<LyricsProvider> p, {String? embedded}) =>
      LyricsService(dao,
          providers: p,
          settings: () => settings,
          readEmbedded: (_) async => embedded);

  test('providers are asked in the configured order; first hit wins', () async {
    final a = _Fake('a'), b = _Fake('b', result: _synced), c = _Fake('c', result: _synced);
    final l = await svc([a, b, c]).lyricsFor(lyricsTrack());
    expect(l!.source, 'b');
    expect([a.calls, b.calls, c.calls], [1, 1, 0]);
    expect((await dao.get('1_2'))!.source, 'b');

    settings = LyricsSettings(order: ['c', 'b', 'a']);
    final l2 = await svc([a, b, c]).lyricsFor(lyricsTrack(), forceRefresh: true);
    expect(l2!.source, 'c');
  });

  test('disabled providers are skipped', () async {
    final a = _Fake('a', result: _synced), b = _Fake('b', result: _synced);
    settings = LyricsSettings(order: ['a', 'b', 'c'], disabled: {'a'});
    final l = await svc([a, b]).lyricsFor(lyricsTrack());
    expect(l!.source, 'b');
    expect(a.calls, 0);
  });

  test('a provider that fails over the network is skipped, not shown',
      () async {
    final a = _Fake('a', down: true), b = _Fake('b', result: _synced);
    final l = await svc([a, b]).lyricsFor(lyricsTrack());
    expect(l!.source, 'b');
  });

  test('all failing throws, naming every provider tried', () async {
    final p = [_Fake('a', down: true), _Fake('b', down: true)];
    try {
      await svc(p).lyricsFor(lyricsTrack());
      fail('should throw');
    } on LyricsUnavailableException catch (e) {
      expect(e.tried, ['Fake a', 'Fake b']);
    }
    expect(await dao.get('1_2'), isNull);
  });

  test('a miss after an outage is not cached as "none"', () async {
    final l = await svc([_Fake('a', down: true), _Fake('b')])
        .lyricsFor(lyricsTrack());
    expect(l, isNull);
    expect(await dao.get('1_2'), isNull);
  });

  test('a clean miss everywhere is cached as none', () async {
    expect(await svc([_Fake('a'), _Fake('b')]).lyricsFor(lyricsTrack()), isNull);
    expect((await dao.get('1_2'))!.source, 'none');
  });

  group('prefer synced', () {
    test('on: a plain result does not stop the search for a synced one',
        () async {
      final a = _Fake('a', result: _plain), b = _Fake('b', result: _synced);
      final l = await svc([a, b]).lyricsFor(lyricsTrack());
      expect(l!.source, 'b');
      expect(l.synced, isTrue);
      expect(a.calls, 1);
    });

    test('on: falls back to the first plain result when none is synced',
        () async {
      final a = _Fake('a', result: _plain), b = _Fake('b');
      final l = await svc([a, b]).lyricsFor(lyricsTrack());
      expect(l!.source, 'a');
      expect(l.plain, 'just words');
      expect((await dao.get('1_2'))!.source, 'a');
    });

    test('off: the first answer wins even if plain', () async {
      settings = settings.copyWith(preferSynced: false);
      final a = _Fake('a', result: _plain), b = _Fake('b', result: _synced);
      final l = await svc([a, b]).lyricsFor(lyricsTrack());
      expect(l!.source, 'a');
      expect(b.calls, 0);
    });
  });

  test('embedded synced lyrics still come first and skip providers', () async {
    final a = _Fake('a', result: _synced);
    final l = await svc([a], embedded: '[00:01.00]x\n[00:02.00]y')
        .lyricsFor(lyricsTrack(localPath: '/m/s.mp3'));
    expect(l!.source, 'embedded');
    expect(a.calls, 0);
  });

  test('the cache is respected and records the provider', () async {
    final a = _Fake('a', result: _synced);
    final s = svc([a]);
    await s.lyricsFor(lyricsTrack());
    final again = await s.lyricsFor(lyricsTrack());
    expect(again!.source, 'a');
    expect(a.calls, 1);
  });

  test('fetchFrom replaces the cached result with the chosen provider',
      () async {
    final a = _Fake('a', result: _plain), b = _Fake('b', result: _synced);
    settings = settings.copyWith(preferSynced: false);
    final s = svc([a, b]);
    expect((await s.lyricsFor(lyricsTrack()))!.source, 'a');

    final picked = await s.fetchFrom(lyricsTrack(), 'b');
    expect(picked!.source, 'b');
    expect((await dao.get('1_2'))!.source, 'b');
    expect((await s.lyricsFor(lyricsTrack()))!.source, 'b');
  });

  test('fetchFrom: a miss keeps the cache; an outage throws', () async {
    final a = _Fake('a', result: _synced);
    final s = svc([a, _Fake('m'), _Fake('d', down: true)]);
    await s.lyricsFor(lyricsTrack());

    expect(await s.fetchFrom(lyricsTrack(), 'm'), isNull);
    expect((await dao.get('1_2'))!.source, 'a');
    await expectLater(s.fetchFrom(lyricsTrack(), 'd'),
        throwsA(isA<LyricsUnavailableException>()));
  });
}
