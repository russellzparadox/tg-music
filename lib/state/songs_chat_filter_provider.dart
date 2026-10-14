import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'storage_providers.dart';

const String songsChatFilterPrefKey = 'songs_chat_filter';

/// Source chats selected in the Songs tab filter (empty = all chats).
/// Persisted in SharedPreferences as a list of chat ids.
final songsChatFilterProvider =
    NotifierProvider<SongsChatFilterNotifier, Set<int>>(
  SongsChatFilterNotifier.new,
);

class SongsChatFilterNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() {
    try {
      final saved = ref
          .read(sharedPreferencesProvider)
          .getStringList(songsChatFilterPrefKey);
      if (saved != null) {
        return {
          for (final s in saved)
            if (int.tryParse(s) != null) int.parse(s),
        };
      }
    } catch (_) {
      // Preferences not available (tests): start with no filter.
    }
    return const {};
  }

  /// Adds the chat if it is not selected, removes it otherwise.
  Future<void> toggle(int chatId) => _save(
        state.contains(chatId)
            ? (Set<int>.of(state)..remove(chatId))
            : (Set<int>.of(state)..add(chatId)),
      );

  /// Replaces the selection with [chatIds].
  Future<void> setAll(Set<int> chatIds) => _save(Set<int>.of(chatIds));

  /// Back to all chats.
  Future<void> clear() => _save(const {});

  Future<void> _save(Set<int> next) async {
    state = next;
    try {
      await ref.read(sharedPreferencesProvider).setStringList(
            songsChatFilterPrefKey,
            [for (final id in next) '$id'],
          );
    } catch (_) {}
  }
}
