import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/recap_dao.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/recap_providers.dart';

final _now = DateTime(2026, 10, 14, 12);

Track _track(int n, {String artist = 'Artist'}) => Track(
  id: Track.makeId(1, n),
  chatId: 1,
  messageId: n,
  fileId: n,
  remoteUniqueId: 'ru_$n',
  title: 'Song $n',
  artist: artist,
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$n.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
  });

  tearDown(() => repo.close());

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        recapDaoProvider.overrideWith((ref) => RecapDao(repo, now: () => _now)),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> addPlay(Track t, DateTime at) async {
    await repo.upsertTracks([t]);
    await repo.database.insert('plays', {
      'track_id': t.id,
      'played_at': at.millisecondsSinceEpoch,
      'listened_ms': 60000,
      'completed': 0,
    });
  }

  test('the period starts on the last 30 days and can be set', () {
    final c = container();
    expect(c.read(recapPeriodProvider), const RecapPeriod.last30Days());

    c.read(recapPeriodProvider.notifier).set(const RecapPeriod.year(2025));
    expect(c.read(recapPeriodProvider), const RecapPeriod.year(2025));
  });

  test('years with plays, newest first', () async {
    await addPlay(_track(1), DateTime(2024, 5, 1));
    await addPlay(_track(2), DateTime(2026, 5, 1));

    final c = container();
    expect(await c.read(recapYearsProvider.future), [2026, 2024]);
  });

  test('the current recap follows the selected period', () async {
    await addPlay(_track(1), DateTime(2025, 5, 1));
    await addPlay(_track(2), DateTime(2026, 5, 1));
    await addPlay(_track(3), DateTime(2026, 5, 2));

    final c = container();
    c.read(recapPeriodProvider.notifier).set(const RecapPeriod.year(2026));
    final r2026 = await c.read(currentRecapProvider.future);
    expect(r2026.period, const RecapPeriod.year(2026));
    expect(r2026.plays, 2);

    c.read(recapPeriodProvider.notifier).set(const RecapPeriod.year(2025));
    final r2025 = await c.read(currentRecapProvider.future);
    expect(r2025.period, const RecapPeriod.year(2025));
    expect(r2025.plays, 1);
  });

  test('the last 30 days recap uses the injected clock', () async {
    await addPlay(_track(1), DateTime(2026, 9, 20));
    await addPlay(_track(2), DateTime(2026, 8, 1));

    final c = container();
    final r = await c.read(
      recapForPeriodProvider(const RecapPeriod.last30Days()).future,
    );
    expect(r.plays, 1);
    expect(r.period.isLast30Days, isTrue);
  });
}
