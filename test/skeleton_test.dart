import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/export_dao.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/lyrics_dao.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/export/media_export_service.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/player/audio_effects.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/storage/cache_manager.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/widget/widget_bridge.dart';

/// Player with no events; the skeletons only need the constructor to run.
class _SilentPlayer extends Fake implements AudioPlayer {
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();
  @override
  Stream<ProcessingState> get processingStateStream =>
      const Stream<ProcessingState>.empty();
  @override
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();
  @override
  Stream<PlayerException> get errorStream =>
      const Stream<PlayerException>.empty();
  @override
  Stream<PlaybackEvent> get playbackEventStream =>
      const Stream<PlaybackEvent>.empty();
  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) => const Stream<Duration>.empty();
  @override
  Future<void> dispose() async {}
}

class _FakeTdClient extends Fake implements TdClient {}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('every skeleton constructs and returns its empty default', () async {
    final repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    addTearDown(repo.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final td = _FakeTdClient();
    final downloads = DownloadService(td, repo);
    final player = PlayerService(downloads, repo, player: _SilentPlayer());
    addTearDown(player.dispose);

    final playlists = PlaylistDao(repo);
    expect(await playlists.playlists(), isEmpty);
    expect(await playlists.tracks(1), isEmpty);
    expect(await playlists.addTracks(1, const ['1_1']), 0);
    expect(await playlists.playlistsContaining('1_1'), isEmpty);

    final lyrics = LyricsDao(repo);
    expect(await lyrics.get('1_1'), isNull);
    final lyricsService = LyricsService(lyrics);
    final track = Track(
      id: '1_1',
      chatId: 1,
      messageId: 1,
      fileId: 1,
      remoteUniqueId: 'ru',
      title: 'Song',
      duration: Duration.zero,
      fileSize: 0,
      mimeType: 'audio/mpeg',
      fileName: 'song.mp3',
      dateAdded: DateTime(2024),
    );
    expect(await lyricsService.lyricsFor(track), isNull);

    final exports = ExportDao(repo);
    expect(await exports.exportedUris(const ['1_1']), isEmpty);
    expect(await exports.isExported('1_1'), isFalse);
    final export = MediaExportService(downloads, exports);
    expect(await export.exportTracks([track]).toList(), isEmpty);
    expect(await export.ensurePermission(), isTrue);

    final sleep = SleepTimerService(player);
    expect(sleep.state.mode, SleepMode.off);
    sleep.dispose();

    final effects = AudioEffects(prefs);
    expect(effects.settings.enabled, isFalse);
    expect(await effects.bands(), isNull);
    expect(effects.pipeline, isNotNull);

    final cache = CacheManager(td, repo, prefs, player);
    expect((await cache.stats()).totalBytes, 0);
    expect(cache.maxBytes, 0);
    expect(await cache.enforceLimit(), 0);

    final bridge = WidgetBridge(player);
    await bridge.start();
    await bridge.dispose();
  });
}
