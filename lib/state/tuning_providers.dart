import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/playback_tuning.dart';

/// Overridden in main() with the instance (G owns the rest).
final playbackTuningProvider = Provider<PlaybackTuning>(
  (ref) => throw UnimplementedError(),
);

/// Yields the current settings, then every change (same pattern as
/// eqSettingsProvider).
final tuningSettingsProvider = StreamProvider<TuningSettings>((ref) async* {
  final tuning = ref.watch(playbackTuningProvider);
  yield tuning.settings;
  yield* tuning.stream;
});
