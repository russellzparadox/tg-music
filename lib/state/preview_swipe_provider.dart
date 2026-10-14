import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/preview_player.dart';
import 'storage_providers.dart';

const String previewSwipePrefKey = 'preview_while_swiping';

/// "Preview songs while swiping" setting (default on): play the next or
/// previous song under the finger. When off, only the picture is previewed.
final previewSwipeProvider = NotifierProvider<PreviewSwipeNotifier, bool>(
  PreviewSwipeNotifier.new,
);

class PreviewSwipeNotifier extends Notifier<bool> {
  @override
  bool build() {
    var on = true;
    try {
      on = ref.read(sharedPreferencesProvider).getBool(previewSwipePrefKey) ??
          true;
    } catch (_) {
      // Preferences not available (tests): keep the default.
    }
    PreviewPrefs.enabled = on;
    return on;
  }

  Future<void> set(bool on) async {
    state = on;
    PreviewPrefs.enabled = on;
    try {
      await ref.read(sharedPreferencesProvider).setBool(previewSwipePrefKey, on);
    } catch (_) {}
  }
}
