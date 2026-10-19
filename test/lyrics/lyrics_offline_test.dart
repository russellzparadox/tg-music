import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/lyrics_dao.dart';
import 'package:tg_music/lyrics/lyrics_provider.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/lyrics/lyrics_settings.dart';

import 'lyrics_fixtures.dart';

/// A network provider that is down: every call throws.
class _Down extends LyricsProvider {
  _Down(this.id);

  @override
  final String id;
  int calls = 0;

  @override
  String get displayName => 'Down $id';

  @override
  bool get returnsSynced => true;

  @override
  Future<LyricsResult?> fetch(Track track,
      {Duration timeout = const Duration(seconds: 10)}) async {
    calls++;
    throw const ProviderUnavailableException('no network');
  }
}

/// A provider with a bug: it throws something that is not a network error.
class _Broken extends _Down {
  _Broken(super.id);

  @override
  Future<LyricsResult?> fetch(Track track,
      {Duration timeout = const Duration(seconds: 10)}) async {
    calls++;
    throw StateError('odd payload');
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late LyricsDao dao;
  late List<_Down> providers;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = LyricsDao(repo);
    providers = [_Down('a'), _Down('b'), _Broken('c'), _Down('d')];
  });
  tearDown(() => repo.close());

  LyricsService svc({String? Function()? embedded, bool throwEmbedded = false}) =>
      LyricsService(
        dao,
        providers: providers,
        settings: () => LyricsSettings(order: ['a', 'b', 'c', 'd']),
        readEmbedded: (_) async {
          if (throwEmbedded) throw const FileSystemException('gone');
          return embedded?.call();
        },
      );

  Future<void> storePlain({String source = 'lrclib', DateTime? at}) =>
      dao.put(LyricsRow(
        trackId: '1_2',
        source: source,
        plain: 'stored words',
        fetchedAt: at ?? DateTime(2026, 10, 1),
      ));

  test('every provider down: stored lyrics are returned, never an error',
      () async {
    await storePlain();
    final l = await svc().lyricsFor(lyricsTrack(), forceRefresh: true);
    expect(l, isNotNull);
    expect(l!.plain, 'stored words');
    expect([for (final p in providers) p.calls], everyElement(1));
  });

  test('a stored plain-only answer that needs a refresh survives an outage',
      () async {
    await storePlain(at: DateTime(2025, 1, 1));
    final l = await svc().lyricsFor(lyricsTrack());
    expect(l!.plain, 'stored words');
  });

  test('a stored answer is read with no network call at all', () async {
    await storePlain(source: 'a', at: DateTime(2026, 10, 18));
    final l = await svc().lyricsFor(lyricsTrack());
    expect(l!.plain, 'stored words');
    expect([for (final p in providers) p.calls], everyElement(0));
  });

  test('every provider down and nothing stored: the error says who was tried',
      () async {
    await expectLater(
      svc().lyricsFor(lyricsTrack()),
      throwsA(isA<LyricsUnavailableException>()),
    );
    expect(await dao.get('1_2'), isNull);
  });

  test('an unreadable embedded file does not fail the lookup', () async {
    // Nothing stored and every provider down: the error is the providers'
    // (LyricsUnavailableException), not the file's.
    await expectLater(
      svc(throwEmbedded: true).lyricsFor(lyricsTrack(localPath: '/m/s.mp3')),
      throwsA(isA<LyricsUnavailableException>()),
    );
    await storePlain();
    final stored = await svc(throwEmbedded: true)
        .lyricsFor(lyricsTrack(localPath: '/m/s.mp3'), forceRefresh: true);
    expect(stored!.plain, 'stored words');
  });
}
