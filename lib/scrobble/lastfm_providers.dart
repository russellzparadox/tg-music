import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../state/storage_providers.dart';
import 'lastfm_client.dart';
import 'lastfm_config.dart';
import 'lastfm_settings.dart';
import 'scrobbler.dart';

/// Pending count and account changes. Has no dependencies, so Settings can
/// read it without starting the scrobbler.
final lastfmActivityProvider = Provider<LastfmActivity>((ref) {
  final activity = LastfmActivity();
  ref.onDispose(activity.dispose);
  return activity;
});

/// The scrobbler, started once and kept for the app's lifetime. The root gate
/// watches it so it stays alive while the library is open.
final lastfmScrobblerProvider = Provider<LastfmScrobbler>((ref) {
  final repo = ref.read(repositoryProvider);
  final scrobbler = LastfmScrobbler(
    snapshots: ref.read(playerServiceProvider).snapshots,
    favoriteChanges: repo.favoriteChanges,
    likedTracks: repo.likedTracks,
    prefs: ref.read(sharedPreferencesProvider),
    activity: ref.read(lastfmActivityProvider),
  )..start();
  ref.onDispose(() => scrobbler.dispose());
  return scrobbler;
});

/// What the Settings section shows.
class LastfmState {
  const LastfmState({
    required this.connected,
    required this.username,
    required this.usingBuiltInKeys,
    required this.hasKeys,
    required this.customKey,
    required this.customSecret,
    required this.scrobbling,
    required this.nowPlaying,
    required this.syncLoves,
    required this.pending,
  });

  final bool connected;
  final String? username;

  /// The build carries a key pair, so the user does not need their own.
  final bool usingBuiltInKeys;

  /// A usable key pair exists (built-in or the user's own).
  final bool hasKeys;
  final String customKey;
  final String customSecret;
  final bool scrobbling;
  final bool nowPlaying;
  final bool syncLoves;
  final int pending;
}

final lastfmProvider = NotifierProvider<LastfmController, LastfmState>(
  LastfmController.new,
);

class LastfmController extends Notifier<LastfmState> {
  @override
  LastfmState build() {
    final activity = ref.read(lastfmActivityProvider);
    void refresh() => state = _read();
    activity.revision.addListener(refresh);
    ref.onDispose(() => activity.revision.removeListener(refresh));
    return _read();
  }

  LastfmSettings get _settings =>
      LastfmSettings(ref.read(sharedPreferencesProvider));

  /// Reads the saved state. Without preferences (tests, early start) the
  /// section shows the not-connected defaults instead of failing.
  LastfmState _read() {
    try {
      final s = _settings;
      return LastfmState(
        connected: s.connected,
        username: s.username,
        usingBuiltInKeys: LastfmKeys.hasBuiltIn,
        hasKeys: s.keys.isComplete,
        customKey: s.customKey,
        customSecret: s.customSecret,
        scrobbling: s.scrobbling,
        nowPlaying: s.nowPlaying,
        syncLoves: s.syncLoves,
        pending: ref.read(lastfmActivityProvider).pending.value,
      );
    } catch (_) {
      return LastfmState(
        connected: false,
        username: null,
        usingBuiltInKeys: LastfmKeys.hasBuiltIn,
        hasKeys: LastfmKeys.hasBuiltIn,
        customKey: '',
        customSecret: '',
        scrobbling: true,
        nowPlaying: true,
        syncLoves: false,
        pending: 0,
      );
    }
  }

  /// Signs in with the username and password. Throws [LastfmException] with
  /// a message to show. The password is not kept.
  Future<void> connect({
    required String username,
    required String password,
  }) async {
    final keys = _settings.keys;
    if (!keys.isComplete) {
      throw const LastfmException('Add a Last.fm API key first.');
    }
    final client = LastfmClient(keys: keys);
    try {
      final session = await client.getMobileSession(
        username: username,
        password: password,
      );
      await _settings.saveSession(
        username: session.name,
        sessionKey: session.key,
      );
    } finally {
      client.close();
    }
    state = _read();
  }

  Future<void> disconnect() async {
    await ref.read(lastfmScrobblerProvider).clearAccount();
    state = _read();
  }

  Future<void> saveCustomKeys(String key, String secret) async {
    await _settings.saveCustomKeys(key, secret);
    state = _read();
  }

  Future<void> setScrobbling(bool on) async {
    await _settings.setScrobbling(on);
    state = _read();
  }

  Future<void> setNowPlaying(bool on) async {
    await _settings.setNowPlaying(on);
    state = _read();
  }

  Future<void> setSyncLoves(bool on) async {
    await _settings.setSyncLoves(on);
    state = _read();
  }
}
