import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import 'data/library_repository.dart';
import 'player/audio_handler.dart';
import 'player/player_service.dart';
import 'state/providers.dart';
import 'telegram/download_service.dart';
import 'telegram/td_client.dart';
import 'ui/app.dart';
import 'ui/screens/error_screen.dart';
import 'ui/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final td = await TdClient.start();
    final repo = await LibraryRepository.open();
    final downloads = DownloadService(td, repo);
    final player = PlayerService(downloads, repo);
    // The handler drives the lock screen and notification; it must share the
    // same PlayerService as the UI, so both come from this scope.
    await AudioService.init(
      builder: () => TgAudioHandler(player),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.amirhosin.tg_music.audio',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: true,
      ),
    );
    runApp(
      ProviderScope(
        overrides: [
          tdClientProvider.overrideWithValue(td),
          repositoryProvider.overrideWithValue(repo),
          downloadServiceProvider.overrideWithValue(downloads),
          playerServiceProvider.overrideWithValue(player),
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
    debugPrint('TG Music failed to start: $e\n$st');
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.build(ColorScheme.fromSeed(seedColor: AppTheme.seed)),
        darkTheme: AppTheme.build(
          ColorScheme.fromSeed(
            seedColor: AppTheme.seed,
            brightness: Brightness.dark,
          ),
        ),
        home: ErrorScreen(title: 'TG Music could not start', message: '$e'),
      ),
    );
  }
}
