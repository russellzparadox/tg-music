import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:permission_handler/permission_handler.dart';

import 'data/library_repository.dart';
import 'state/providers.dart';
import 'telegram/td_client.dart';
import 'ui/app.dart';
import 'ui/screens/error_screen.dart';
import 'ui/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.amirhosin.tg_music.audio',
      androidNotificationChannelName: 'Playback',
      androidNotificationOngoing: true,
    );
    final td = await TdClient.start();
    final repo = await LibraryRepository.open();
    runApp(
      ProviderScope(
        overrides: [
          tdClientProvider.overrideWithValue(td),
          repositoryProvider.overrideWithValue(repo),
        ],
        child: const App(),
      ),
    );
    unawaited(Permission.notification.request().catchError((Object _) => PermissionStatus.denied));
  } catch (e, st) {
    debugPrint('TG Music failed to start: $e\n$st');
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.build(ColorScheme.fromSeed(seedColor: AppTheme.seed)),
        darkTheme: AppTheme.build(ColorScheme.fromSeed(
          seedColor: AppTheme.seed,
          brightness: Brightness.dark,
        )),
        home: ErrorScreen(
          title: 'TG Music could not start',
          message: '$e',
        ),
      ),
    );
  }
}
