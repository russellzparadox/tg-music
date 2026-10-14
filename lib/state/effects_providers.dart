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

/// The band layout, re-read whenever the audio side reports a change (a track
/// loaded, the device answered late). Bands are null while waiting for audio
/// or when the device has no equalizer; [bandsStatusProvider] says which.
final eqBandsProvider = FutureProvider.autoDispose<EqBands?>((ref) {
  final effects = ref.watch(audioEffectsProvider);
  final sub = effects.bandsChanges.listen((_) => ref.invalidateSelf());
  ref.onDispose(sub.cancel);
  return effects.bands();
});

/// Synchronous-looking status for the screen: seeded with the current value,
/// then updated on every change, so no loading state is shown for it.
final bandsStatusProvider = StreamProvider<EqBandsStatus>((ref) {
  return ref.watch(audioEffectsProvider).bandsStream;
});
