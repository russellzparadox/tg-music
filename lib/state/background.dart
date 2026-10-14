import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../telegram/auth_service.dart';
import 'providers.dart';
import 'sleep_providers.dart';
import 'storage_providers.dart';
import 'widget_providers.dart';

/// Starts long-lived services once the user is logged in. Watched by the ready
/// screen in app.dart.
final backgroundServicesProvider = Provider<void>((ref) {
  final auth = ref.watch(authStateProvider).value;
  if (auth is! AuthReady) return;
  ref.read(sleepTimerServiceProvider); // C
  final sync = ref.read(syncServiceProvider); // F
  sync.startLive();
  unawaited(sync.syncNew());
  ref.onDispose(sync.stopLive);
  unawaited(ref.read(cacheManagerProvider).enforceLimit()); // G
  ref.read(widgetBridgeProvider); // H
});
