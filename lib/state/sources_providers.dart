import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/tg_chat.dart';
import '../data/library_repository.dart';
import 'background.dart';
import 'device_music_providers.dart';
import 'providers.dart';
import 'storage_providers.dart';
import 'youtube_providers.dart';

/// Preference: Telegram on (true) or off (false). Absent until the user picks
/// on the Welcome screen, which is shown while it is null.
const telegramEnabledKey = 'telegram_enabled';

/// Set once Telegram has been signed in on this phone. While it is set, the
/// app opens the library from the local database at once and connects in the
/// background: the sign-in screens show only when TDLib asks for a step.
const telegramSessionKey = 'telegram_session_ready';

class TelegramSessionNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref.read(sharedPreferencesProvider).getBool(telegramSessionKey) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Remembers a ready session. Called when TDLib reports it is signed in.
  Future<void> markReady() async {
    if (state) return;
    state = true;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setBool(telegramSessionKey, true);
    } catch (_) {}
  }
}

final telegramSessionReadyProvider =
    NotifierProvider<TelegramSessionNotifier, bool>(
      TelegramSessionNotifier.new,
    );

/// Telegram on, off, or not chosen yet (null). Off means the app is a local
/// media player: TDLib is never started and Telegram songs are hidden.
class TelegramEnabledNotifier extends Notifier<bool?> {
  @override
  bool? build() {
    try {
      return ref.read(sharedPreferencesProvider).getBool(telegramEnabledKey);
    } catch (_) {
      return null;
    }
  }

  /// Turns Telegram on or off. Off hides Telegram songs (rows stay in the
  /// database) and stops the Telegram work; on shows them again.
  Future<void> set(bool on) async {
    final wasOn = state == true;
    state = on;
    final repo = ref.read(repositoryProvider);
    repo.setTelegramVisible(on);
    repo.notifyChanged();
    try {
      await ref.read(sharedPreferencesProvider).setBool(telegramEnabledKey, on);
    } catch (_) {}
    if (on == wasOn) return;
    final control = ref.read(telegramControlProvider);
    if (on) {
      await control.resume();
    } else {
      await control.stop();
    }
  }
}

final telegramEnabledProvider =
    NotifierProvider<TelegramEnabledNotifier, bool?>(
      TelegramEnabledNotifier.new,
    );

/// True only while Telegram is switched on. Every Telegram-dependent provider
/// checks this before it reads the TDLib client or the auth state.
final telegramOnProvider = Provider<bool>(
  (ref) => ref.watch(telegramEnabledProvider) == true,
);

/// Starts and stops the Telegram work when the switch changes. Overridden in
/// tests with a recording fake.
abstract class TelegramControl {
  /// Stops live sync and TDLib's network use. Keeps every Telegram row.
  Future<void> stop();

  /// Starts TDLib's network use again. Live sync starts when the Telegram
  /// gate opens.
  Future<void> resume();
}

class _RealTelegramControl implements TelegramControl {
  _RealTelegramControl(this.ref);
  final Ref ref;

  @override
  Future<void> stop() async {
    // Dropping the provider runs its dispose, which stops the live sync.
    ref.invalidate(telegramBackgroundProvider);
    await ref.read(tdClientProvider).setNetworkEnabled(false);
  }

  @override
  Future<void> resume() => ref.read(tdClientProvider).setNetworkEnabled(true);
}

final telegramControlProvider = Provider<TelegramControl>(
  (ref) => _RealTelegramControl(ref),
);

/// Once per install: a user who already had Telegram keeps it on. Runs before
/// the first frame, so the Welcome screen never shows to them.
Future<void> migrateTelegramChoice(
  SharedPreferences prefs,
  LibraryRepository repo,
) async {
  if (prefs.getBool(telegramEnabledKey) != null) return;
  if (await repo.hasTelegramSession()) {
    await prefs.setBool(telegramEnabledKey, true);
    // The library was signed in before: open it without waiting for TDLib.
    await prefs.setBool(telegramSessionKey, true);
  }
}

/// Source chats for the chat filters: none while Telegram is off.
final filterChatsProvider = Provider<AsyncValue<List<SourceChat>>>((ref) {
  if (!ref.watch(telegramOnProvider)) {
    return const AsyncData(<SourceChat>[]);
  }
  return ref.watch(sourceChatsProvider);
});

/// Number of YouTube songs in the library.
final youtubeSongCountProvider = FutureProvider<int>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(repositoryProvider).youtubeTrackCount();
});

/// Chat-filter ids of the pseudo-sources that have songs to show: "On this
/// device" while device music is on and has songs, and "YouTube Music" while
/// YouTube Music is on and has songs.
final sourceFilterIdsProvider = Provider<Set<int>>((ref) {
  final deviceOn = ref.watch(deviceFilterIdsProvider).isNotEmpty;
  final deviceCount = ref.watch(deviceSongCountProvider).value ?? 0;
  final ytCount = ref.watch(youtubeSongCountProvider).value ?? 0;
  return {
    if (deviceOn && deviceCount > 0) LibraryRepository.deviceChatId,
    if (ref.watch(youTubeEnabledProvider) && ytCount > 0)
      LibraryRepository.youtubeChatId,
  };
});

/// Preference: the user skipped the first-run chat picker. While set, the
/// library opens even with no source chat; Home's empty state offers
/// "Choose chats".
const chatPickerSkippedKey = 'chat_picker_skipped';

class ChatPickerSkippedNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref
              .read(sharedPreferencesProvider)
              .getBool(chatPickerSkippedKey) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> set(bool skipped) async {
    state = skipped;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setBool(chatPickerSkippedKey, skipped);
    } catch (_) {}
  }
}

final chatPickerSkippedProvider =
    NotifierProvider<ChatPickerSkippedNotifier, bool>(
      ChatPickerSkippedNotifier.new,
    );
