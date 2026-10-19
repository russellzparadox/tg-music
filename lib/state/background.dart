import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../telegram/auth_service.dart';
import 'providers.dart';
import 'device_music_providers.dart';
import 'queue_providers.dart';
import 'sleep_providers.dart';
import 'storage_providers.dart';
import 'widget_providers.dart';

/// Starts long-lived services once the user is logged in. Watched by the ready
/// screen in app.dart.
final backgroundServicesProvider = Provider<void>((ref) {
  // Rebuild only when the ready flag changes, not on every auth emission.
  final ready = ref.watch(
    authStateProvider.select((a) => a.value is AuthReady),
  );
  if (!ready) return;
  ref.read(sleepTimerServiceProvider); // C
  final sync = ref.read(syncServiceProvider); // F
  sync.startLive();
  unawaited(sync.syncNew());
  ref.onDispose(sync.stopLive);
  unawaited(ref.read(cacheManagerProvider).enforceLimit()); // G
  // Device music (only when turned on): refresh the songs on the phone.
  unawaited(ref.read(deviceMusicServiceProvider).syncOnStart());
  ref.read(widgetBridgeProvider); // H
  final queue = ref.read(queuePersistenceProvider); // C
  // start() only AFTER restore, so the empty startup queue never overwrites
  // the saved one.
  unawaited(queue.restore().whenComplete(queue.start));
  ref.onDispose(queue.dispose);
});
