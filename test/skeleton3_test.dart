import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/backup/backup_service.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/home_dao.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/plays_dao.dart';
import 'package:tg_music/data/search_history_dao.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/playback_tuning.dart';
import 'package:tg_music/player/queue_persistence.dart';
import 'package:tg_music/player/queue_store.dart';
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/state/backup_providers.dart';
import 'package:tg_music/state/home_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/queue_providers.dart';
import 'package:tg_music/state/recycle_bin_providers.dart';
import 'package:tg_music/state/sort_filter_providers.dart';
import 'package:tg_music/state/stats_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/tuning_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/message_delete_service.dart';

/// Player with empty streams and no behaviour: enough to construct a
/// PlayerService. Unused members throw.
class _SilentPlayer implements AudioPlayer {
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();
  @override
  Stream<ProcessingState> get processingStateStream =>
      const Stream<ProcessingState>.empty();
  @override
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();
  @override
  Stream<PlayerException> get errorStream => const Stream<PlayerException>.empty();
  @override
  Stream<PlaybackEvent> get playbackEventStream =>
      const Stream<PlaybackEvent>.empty();
  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) =>
      const Stream<Duration>.empty();
  @override
  ProcessingState get processingState => ProcessingState.idle;
  @override
  bool get playing => false;
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => null;
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoDownloads implements DownloadService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _track(String id) => Track(
      id: id,
      chatId: 1,
      messageId: 1,
      fileId: 1,
      remoteUniqueId: 'ru_$id',
      title: id,
      duration: const Duration(minutes: 3),
      fileSize: 1,
      mimeType: 'audio/mpeg',
      fileName: '$id.mp3',
      dateAdded: DateTime(2024),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late SharedPreferences prefs;
  late PlayerService player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    player = PlayerService(_NoDownloads(), repo, player: _SilentPlayer());
  });

  tearDown(() async {
    await player.dispose();
    await repo.close();
  });

  test('every skeleton DAO and service constructs and answers', () async {
    final plays = PlaysDao(repo);
    expect(await plays.summary(StatsPeriod.week), isA<StatsSummary>());
    expect(await plays.history(), isEmpty);

    final home = HomeDao(repo);
    expect(await home.quickPicks(), isEmpty);

    final search = SearchHistoryDao(repo);
    expect(await search.recent(), isEmpty);

    final tuning = PlaybackTuning(prefs, player);
    expect(tuning.settings.isDefault, isTrue);
    await tuning.applySaved();

    final backup = BackupService(repo, prefs, now: () => DateTime(2026, 10, 14));
    expect(backup.suggestedFileName(), 'tg-music-backup-2026-10-14.tgmbackup');
    await expectLater(ChannelBackupFiles().open(), throwsA(isA<StateError>()));

    final queue = QueuePersistence(
        player: player, store: QueueStore(prefs), repo: repo);
    await queue.restore();
    queue.start();
    queue.dispose();

    expect(await MessageDeleteService().deleteFromChat(_track('1_1')),
        DeleteResult.failed);
  });

  test('TuningSettings compares by value', () {
    expect(const TuningSettings(), TuningSettings.defaults);
    expect(const TuningSettings(speed: 1.5).isDefault, isFalse);
    expect(const TuningSettings(speed: 1.5).copyWith(speed: 1.0).isDefault, isTrue);
  });

  test('providers resolve with the fakes', () async {
    final container = ProviderContainer(overrides: [
      repositoryProvider.overrideWithValue(repo),
      sharedPreferencesProvider.overrideWithValue(prefs),
      playerServiceProvider.overrideWithValue(player),
      playbackTuningProvider.overrideWithValue(PlaybackTuning(prefs, player)),
    ]);
    addTearDown(container.dispose);

    expect(await container.read(recentSearchesProvider.future), isEmpty);
    expect(await container.read(hiddenTracksProvider.future), isEmpty);
    expect(await container.read(statsSummaryProvider.future), isA<StatsSummary>());
    expect(await container.read(quickPicksProvider.future), isEmpty);
    expect(container.read(backupServiceProvider), isA<BackupService>());
    expect(container.read(backupFilesProvider), isA<ChannelBackupFiles>());
    expect(container.read(queuePersistenceProvider), isA<QueuePersistence>());
    expect(container.read(statsPeriodProvider), StatsPeriod.month);
    expect(container.read(playerBackgroundProvider), PlayerBackgroundStyle.standard);
    expect(container.read(blackThemeProvider), isFalse);
    expect(container.read(allowChatDeleteProvider), isFalse);
    expect(container.read(trackListPrefsProvider('songs')).sort, TrackSort.title);
    container.listen(tuningSettingsProvider, (a, b) {});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(container.read(tuningSettingsProvider).value, TuningSettings.defaults);
  });

  test('the chat-delete preference defaults off and persists', () async {
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
    ]);
    addTearDown(container.dispose);

    expect(container.read(allowChatDeleteProvider), isFalse);
    await container.read(allowChatDeleteProvider.notifier).set(true);
    expect(container.read(allowChatDeleteProvider), isTrue);
    expect(prefs.getBool(allowChatDeletePrefKey), isTrue);
    expect(RecycleBinPrefs(prefs).allowChatDelete, isTrue);
  });
}
