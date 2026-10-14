import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/track.dart';
import '../data/recycle_bin_dao.dart';
import 'providers.dart';
import 'storage_providers.dart';

final recycleBinDaoProvider = Provider<RecycleBinDao>(
    (ref) => RecycleBinDao(ref.watch(repositoryProvider)));

/// Hidden tracks, most recently hidden first. Refreshes with the library.
final hiddenTracksProvider = FutureProvider.autoDispose<List<Track>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(recycleBinDaoProvider).hiddenTracks();
});

/// Preference key: may the app delete messages in Telegram chats (package J)?
const allowChatDeletePrefKey = 'allow_chat_delete';

/// Reads and writes the chat-delete setting. Default off.
class RecycleBinPrefs {
  RecycleBinPrefs(this.prefs);
  final SharedPreferences prefs;

  bool get allowChatDelete => prefs.getBool(allowChatDeletePrefKey) ?? false;

  Future<void> setAllowChatDelete(bool on) =>
      prefs.setBool(allowChatDeletePrefKey, on);
}

final recycleBinPrefsProvider = Provider<RecycleBinPrefs>(
    (ref) => RecycleBinPrefs(ref.watch(sharedPreferencesProvider)));

/// "Allow deleting from chats" setting (default off), persisted.
final allowChatDeleteProvider =
    NotifierProvider<AllowChatDeleteNotifier, bool>(
        AllowChatDeleteNotifier.new);

class AllowChatDeleteNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref.read(recycleBinPrefsProvider).allowChatDelete;
    } catch (_) {
      return false; // preferences not available (tests)
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await ref.read(recycleBinPrefsProvider).setAllowChatDelete(on);
    } catch (_) {}
  }
}
