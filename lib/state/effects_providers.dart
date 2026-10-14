import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/audio_effects.dart';

/// Overridden in main() with the instance that owns the audio pipeline.
final audioEffectsProvider = Provider<AudioEffects>(
  (ref) => throw UnimplementedError(),
);

final eqSettingsProvider = StreamProvider<EqSettings>((ref) async* {
  final effects = ref.watch(audioEffectsProvider);
  yield effects.settings;
  yield* effects.settingsStream;
});

/// autoDispose so that reopening the screen after the first track has loaded
/// asks the device again, instead of showing the earlier "not yet" answer.
final eqBandsProvider = FutureProvider.autoDispose<EqBands?>(
  (ref) => ref.watch(audioEffectsProvider).bands(),
);
