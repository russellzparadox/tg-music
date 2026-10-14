import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/stereo_pan.dart';
import 'storage_providers.dart';

const String stereoSwipePrefKey = 'stereo_swipe_effect';

/// "Stereo swipe effect" setting (default on): pan the audio with the track
/// swipe gesture.
final stereoSwipeProvider = NotifierProvider<StereoSwipeNotifier, bool>(
  StereoSwipeNotifier.new,
);

class StereoSwipeNotifier extends Notifier<bool> {
  @override
  bool build() {
    var on = true;
    try {
      on = ref.read(sharedPreferencesProvider).getBool(stereoSwipePrefKey) ??
          true;
    } catch (_) {
      // Preferences not available (tests): keep the default.
    }
    StereoPan.enabled = on;
    return on;
  }

  Future<void> set(bool on) async {
    state = on;
    StereoPan.enabled = on;
    try {
      await ref.read(sharedPreferencesProvider).setBool(stereoSwipePrefKey, on);
    } catch (_) {}
  }
}
