import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';
import 'storage_providers.dart';
import 'sort_filter_providers.dart';
import 'youtube_providers.dart';

/// The user's own choice of the Home "Downloaded only" filter, kept in prefs.
/// The filter is on by itself while offline; this choice comes back online.
class HomeDownloadedOnlyNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      return prefs.getBool(downloadedFilterPrefKey('home')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Saves the choice. Offline, the chip cannot be changed, so the saved
  /// choice is never overwritten by the automatic filter.
  Future<void> set(bool on) async {
    state = on;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setBool(downloadedFilterPrefKey('home'), on);
    } catch (_) {}
  }
}

final homeDownloadedOnlyProvider =
    NotifierProvider<HomeDownloadedOnlyNotifier, bool>(
      HomeDownloadedOnlyNotifier.new,
    );

/// Video ids of the YouTube songs whose stream is cached on the phone. Read
/// only while a "Downloaded only" filter is on. Failures give an empty set:
/// downloaded songs still show.
final cachedYoutubeIdsProvider = FutureProvider.autoDispose<Set<String>>((
  ref,
) async {
  ref.watch(libraryVersionProvider);
  try {
    return await ref.watch(ytPlaybackProvider).cachedVideoIds();
  } catch (_) {
    return <String>{};
  }
});
