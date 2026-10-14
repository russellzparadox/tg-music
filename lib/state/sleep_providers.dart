import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/sleep_timer.dart';
import 'providers.dart';

/// Owns the sleep timer; disposed with the provider container.
final sleepTimerServiceProvider = Provider<SleepTimerService>((ref) {
  final service = SleepTimerService(ref.watch(playerServiceProvider));
  ref.onDispose(service.dispose);
  return service;
});

/// Emits the current state first, then every change.
final sleepTimerStateProvider = StreamProvider<SleepTimerState>((ref) async* {
  final service = ref.watch(sleepTimerServiceProvider);
  yield service.state;
  yield* service.states;
});
