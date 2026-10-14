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

final eqBandsProvider = FutureProvider<EqBands?>(
  (ref) => ref.watch(audioEffectsProvider).bands(),
);
