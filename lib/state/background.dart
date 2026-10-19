import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';
import 'device_music_providers.dart';
import 'queue_providers.dart';
import 'sleep_providers.dart';
import 'storage_providers.dart';
import 'widget_providers.dart';

/// Starts the services every session runs, Telegram or not: the queue, the
/// sleep timer, the home widget and device music. Watched by the library
/// gate, so it runs once per app start.
final backgroundServicesProvider = Provider<void>((ref) {
  ref.read(sleepTimerServiceProvider); // C
  // Device music (only when turned on): refresh the songs on the phone.
  unawaited(ref.read(deviceMusicServiceProvider).syncOnStart());
  ref.read(widgetBridgeProvider); // H
  final queue = ref.read(queuePersistenceProvider); // C
  // start() only AFTER restore, so the empty startup queue never overwrites
  // the saved one.
  unawaited(queue.restore().whenComplete(queue.start));
  ref.onDispose(queue.dispose);
});

/// The Telegram background work: live sync of new messages, the catch-up
/// sync, and the cache limit. Watched only by the Telegram ready gate. Turning
/// Telegram off invalidates it, which runs its dispose and stops the sync.
final telegramBackgroundProvider = Provider<void>((ref) {
  final sync = ref.read(syncServiceProvider); // F
  sync.startLive();
  unawaited(sync.syncNew().catchError((Object _) {}));
  ref.onDispose(sync.stopLive);
  unawaited(ref.read(cacheManagerProvider).enforceLimit()); // G
});
