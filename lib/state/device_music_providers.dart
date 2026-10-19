import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/library_repository.dart';
import '../device/device_music_service.dart';
import 'providers.dart';
import 'storage_providers.dart';

final deviceMusicPrefsProvider = Provider<DeviceMusicPrefs>(
  (ref) => DeviceMusicPrefs(ref.watch(sharedPreferencesProvider)),
);

final deviceMusicPlatformProvider = Provider<DeviceMusicPlatform>(
  (ref) => MethodChannelDeviceMusic(),
);

final deviceMusicServiceProvider = Provider<DeviceMusicService>((ref) {
  final service = DeviceMusicService(
    repo: ref.watch(repositoryProvider),
    platform: ref.watch(deviceMusicPlatformProvider),
    prefs: ref.watch(deviceMusicPrefsProvider),
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

/// Device music on or off (default off). Turning it on is done by the
/// settings group, which scans first and only then calls [set].
class DeviceMusicEnabledNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref.read(deviceMusicPrefsProvider).enabled;
    } catch (_) {
      return false;
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await ref.read(deviceMusicPrefsProvider).setEnabled(on);
    } catch (_) {}
  }
}

final deviceMusicEnabledProvider =
    NotifierProvider<DeviceMusicEnabledNotifier, bool>(
      DeviceMusicEnabledNotifier.new,
    );

/// Folders (absolute paths) whose songs are left out of the library.
class DeviceMusicExcludedNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    try {
      return ref.read(deviceMusicPrefsProvider).excludedFolders;
    } catch (_) {
      return const {};
    }
  }

  Future<void> toggle(String folder) async {
    final next = Set<String>.of(state);
    if (!next.remove(folder)) next.add(folder);
    state = next;
    try {
      await ref.read(deviceMusicPrefsProvider).setExcludedFolders(next);
    } catch (_) {}
  }
}

final deviceMusicExcludedProvider =
    NotifierProvider<DeviceMusicExcludedNotifier, Set<String>>(
      DeviceMusicExcludedNotifier.new,
    );

/// Number of device songs in the library.
final deviceSongCountProvider = FutureProvider<int>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(repositoryProvider).deviceTrackCount();
});

/// Progress of the running device sync; null when none runs.
final deviceSyncProgressProvider = StreamProvider<DeviceSyncProgress?>(
  (ref) => ref.watch(deviceMusicServiceProvider).progress,
);

/// The chat-filter id of device songs ("On this device"), only while device
/// music is on. Added to the known chat ids by the chat filter and the Songs
/// list.
final deviceFilterIdsProvider = Provider<Set<int>>((ref) {
  return ref.watch(deviceMusicEnabledProvider)
      ? {LibraryRepository.deviceChatId}
      : const <int>{};
});
