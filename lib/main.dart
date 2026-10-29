import 'dart:async';

import 'dart:ui' show PlatformDispatcher;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/analysis_channel.dart';
import 'audio/analysis_service.dart';
import 'core/diagnostics.dart';
import 'data/library_repository.dart';
import 'data/track_analysis_dao.dart';
import 'player/audio_effects.dart';
import 'player/audio_handler.dart';
import 'player/automix_wiring.dart';
import 'player/mix_deck.dart';
import 'player/next_track_picker.dart';
import 'player/player_service.dart';
import 'player/playback_tuning.dart';
import 'state/analysis_providers.dart';
import 'state/effects_providers.dart';
import 'state/fade_providers.dart';
import 'state/providers.dart';
import 'state/storage_providers.dart';
import 'state/tuning_providers.dart';
import 'state/sources_providers.dart';
import 'state/yt_account_providers.dart';
import 'state/youtube_providers.dart';
import 'telegram/download_service.dart';
import 'telegram/td_client.dart';
import 'youtube/innertube/innertube_client.dart';
import 'youtube/innertube/music_api.dart';
import 'youtube/auth/yt_cookie_channel.dart';
import 'youtube/auth/yt_session.dart';
import 'youtube/explode_fallback.dart';
import 'youtube/stream_resolver.dart';
import 'youtube/yt_playback.dart';
import 'ui/app.dart';
import 'ui/screens/error_screen.dart';
import 'ui/theme/app_theme.dart';

/// Records uncaught errors in [Diagnostics], then runs the handlers that were
/// installed before, so the default error reporting is unchanged.
void _installErrorLogging() {
  final previousFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    Diagnostics.recordError('flutter', details.exception, details.stack);
    if (previousFlutter != null) {
      previousFlutter(details);
    } else {
      FlutterError.presentError(details);
    }
  };
  final previousPlatform = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    Diagnostics.recordError('platform', error, stack);
    return previousPlatform?.call(error, stack) ?? false;
  };
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Edge-to-edge for both the startup error screen and the app.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  _installErrorLogging();
  Diagnostics.log('app', 'starting');
  try {
    // TDLib starts on its first request, so a session that stays off
    // Telegram never starts it.
    final td = TdClient.create();
    final repo = await LibraryRepository.open();
    final downloads = DownloadService(td, repo);
    final prefs = await SharedPreferences.getInstance();
    await migrateTelegramChoice(prefs, repo);
    repo.setTelegramVisible(prefs.getBool(telegramEnabledKey) == true);
    // The equalizer lives in the player's pipeline, so the effects object is
    // built first and its pipeline is handed to the AudioPlayer.
    final effects = AudioEffects(prefs);
    final audioPlayer = AudioPlayer(audioPipeline: effects.pipeline);
    final analysis = AnalysisService(
      analyzer: ChannelTrackAnalyzer(),
      dao: TrackAnalysisDao(repo),
      tracksByIds: repo.tracksByIds,
      downloadedTracks: repo.downloadedTracks,
    );
    // YouTube Music: streams, cache and downloads. Progress goes to the same
    // stream the Telegram downloads use, so the rows show it alike.
    // The sign-in (cookie from SharedPreferences, see yt_session.dart) signs
    // every InnerTube request while it is stored.
    final ytSession = YtSession(
      store: PrefsCookieStore(prefs),
      webCookies: YtCookieChannel(),
    );
    await ytSession.load();
    final ytApi = YtMusicApi(
      client: InnertubeClient(locale: YtLocale.fromDevice(), auth: ytSession),
    );
    final youtube = YtPlayback(
      resolver: YtStreamResolver(
        player: ytApi,
        fallback: YoutubeExplodeFallback(),
      ),
      repo: repo,
      onProgress: (id, done, total, {completed = false}) =>
          downloads.reportExternalProgress(
            DownloadProgress(id, done, total, completed: completed),
          ),
    );
    repo.setYoutubeVisible(prefs.getBool(youtubeEnabledKey) ?? true);
    final player = PlayerService(
      downloads,
      repo,
      player: audioPlayer,
      analysisLookup: mixLookupFor(analysis),
      analysisPrefetch: analysis.prefetch,
      // Each deck gets its own EQ pipeline with the user's settings.
      mixDeckFactory: () =>
          MixDeck(effects: effects.buildDeckEffects()),
      nextTrackPicker: NextTrackPicker(
        source: () => mixCandidatesFrom(analysis),
        // Read per pick: the style the user has now, not the one at launch.
        style: () => FadePrefs.mixStyle,
      ),
      youtube: youtube,
    );
    // Background analysis waits while AutoMix mixes, and stops when idle; a
    // library change starts it again.
    analysis.isBusy = () => player.mixSoon;
    analysis.startBackground();
    repo.changes.listen((_) => analysis.startBackground());
    await effects.attach(audioPlayer);
    final tuning = PlaybackTuning(prefs, player);
    unawaited(tuning.applySaved());
    // The handler drives the lock screen and notification; it must share the
    // same PlayerService as the UI, so both come from this scope.
    await AudioService.init(
      builder: () => TgAudioHandler(player),
      config: const AudioServiceConfig(
        // Embedded covers can be several thousand px; the notification needs less.
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
        androidNotificationChannelId: 'com.amirhosin.tg_music.audio',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: true,
        androidNotificationIcon: 'drawable/ic_stat_music',
      ),
    );
    runApp(
      ProviderScope(
        overrides: [
          tdClientProvider.overrideWithValue(td),
          repositoryProvider.overrideWithValue(repo),
          downloadServiceProvider.overrideWithValue(downloads),
          playerServiceProvider.overrideWithValue(player),
          ytPlaybackProvider.overrideWithValue(youtube),
          ytApiProvider.overrideWithValue(ytApi),
          ytSessionProvider.overrideWithValue(ytSession),
          sharedPreferencesProvider.overrideWithValue(prefs),
          audioEffectsProvider.overrideWithValue(effects),
          playbackTuningProvider.overrideWithValue(tuning),
          analysisServiceProvider.overrideWithValue(analysis),
        ],
        child: const App(),
      ),
    );
    unawaited(
      Permission.notification.request().catchError(
        (Object _) => PermissionStatus.denied,
      ),
    );
  } catch (e, st) {
    Diagnostics.recordError('app', 'failed to start', st);
    Diagnostics.log('app', 'failed to start: $e');
    debugPrint('TG Music failed to start: $e\n$st');
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        darkTheme: AppTheme.build(AppTheme.fallbackScheme(Brightness.dark)),
        home: ErrorScreen(title: 'TG Music could not start', message: '$e'),
      ),
    );
  }
}
