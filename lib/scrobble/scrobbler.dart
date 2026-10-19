import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../player/player_service.dart';
import 'lastfm_client.dart';
import 'lastfm_settings.dart';
import 'scrobble_models.dart';
import 'scrobble_tracker.dart';

/// What the Settings section listens to. Owned by its provider, so reading it
/// needs no player or library.
class LastfmActivity {
  /// Listens waiting to be sent.
  final ValueNotifier<int> pending = ValueNotifier<int>(0);

  /// Bumps when the account or its queues change, so the UI can re-read them.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void dispose() {
    pending.dispose();
    revision.dispose();
  }
}

/// Sends now playing, scrobbles and loves to Last.fm for the app's lifetime.
///
/// Listens are queued in preferences first, so nothing is lost offline. The
/// queue is sent after every new listen and again with backoff while sending
/// fails.
class LastfmScrobbler {
  LastfmScrobbler({
    required this._snapshots,
    required this._favoriteChanges,
    required this._likedTracks,
    required SharedPreferences prefs,
    http.Client? httpClient,
    DateTime Function()? clock,
    LastfmActivity? activity,
    this.retryBase = const Duration(seconds: 30),
    this.retryMax = const Duration(minutes: 15),
  }) : _settings = LastfmSettings(prefs),
       _http = httpClient ?? http.Client(),
       _ownsHttp = httpClient == null,
       _clock = clock ?? DateTime.now,
       activity = activity ?? LastfmActivity(),
       _retryDelay = retryBase {
    pending.value = _settings.loadScrobbles().length;
  }

  static const int _batch = LastfmClient.maxScrobbleBatch;

  final Stream<PlayerSnapshot> _snapshots;
  final Stream<void> _favoriteChanges;
  final Future<List<Track>> Function() _likedTracks;
  final LastfmSettings _settings;
  final http.Client _http;
  final bool _ownsHttp;
  final DateTime Function() _clock;
  final Duration retryBase;
  final Duration retryMax;

  final ScrobbleTracker _tracker = ScrobbleTracker();

  final LastfmActivity activity;
  ValueNotifier<int> get pending => activity.pending;
  ValueNotifier<int> get revision => activity.revision;

  StreamSubscription<PlayerSnapshot>? _snapSub;
  StreamSubscription<void>? _favSub;
  Future<void> _favChain = Future<void>.value();
  Future<void>? _inFlight;
  Timer? _retryTimer;
  Duration _retryDelay;
  bool _disposed = false;

  void start() {
    if (_snapSub != null || _disposed) return;
    _snapSub = _snapshots.listen(_onSnapshot, onError: (Object _) {});
    _favSub = _favoriteChanges.listen((_) => _queueLoveCheck());
    _queueLoveCheck();
    unawaited(flush());
  }

  Future<void> dispose() async {
    _disposed = true;
    _retryTimer?.cancel();
    await _snapSub?.cancel();
    await _favSub?.cancel();
    if (_ownsHttp) _http.close();
  }

  /// Forgets the account and its queues, locally.
  Future<void> clearAccount() async {
    _retryTimer?.cancel();
    _retryDelay = retryBase;
    await _settings.clearAccount();
    _publish();
  }

  /// Sends everything queued. Calls made while one is running share it.
  Future<void> flush() => _inFlight ??= _flushOnce().whenComplete(() {
    _inFlight = null;
  });

  LastfmClient? _client() {
    final keys = _settings.keys;
    if (!keys.isComplete) return null;
    return LastfmClient(keys: keys, httpClient: _http);
  }

  void _onSnapshot(PlayerSnapshot s) {
    if (_disposed) return;
    final actions = _tracker.update(
      track: s.current,
      playing: s.playing,
      position: s.position,
      now: _clock(),
    );
    if (!_settings.connected) return;
    for (final action in actions) {
      if (action is NowPlayingAction) {
        if (_settings.nowPlaying) unawaited(_sendNowPlaying(action.info));
      } else if (action is SubmitScrobbleAction) {
        if (_settings.scrobbling) unawaited(_enqueueScrobble(action.scrobble));
      }
    }
  }

  Future<void> _sendNowPlaying(ScrobbleInfo info) async {
    final client = _client();
    final key = _settings.sessionKey;
    if (client == null || key == null) return;
    try {
      await client.updateNowPlaying(sessionKey: key, info: info);
    } on LastfmException catch (e) {
      // Now playing is not queued: a stale one is useless. Only a dead
      // session needs action here.
      if (e.isSessionDead) await _disconnectDead(e);
    } finally {
      client.close();
    }
  }

  Future<void> _enqueueScrobble(PendingScrobble scrobble) async {
    if (!_settings.connected) return;
    final queue = _settings.loadScrobbles()..add(scrobble);
    final saved = _settings.saveScrobbles(queue);
    _publish();
    unawaited(flush());
    await saved;
  }

  void _queueLoveCheck() {
    _favChain = _favChain.then((_) => _checkLoves()).catchError((Object e) {
      Diagnostics.log('lastfm', 'love check failed: $e');
    });
  }

  /// Compares the liked songs with the last snapshot. New likes and unlikes
  /// are queued for Last.fm when "Sync loves" is on. The snapshot is kept up
  /// to date either way, so turning the setting on later sends only new ones.
  Future<void> _checkLoves() async {
    if (_disposed) return;
    final liked = await _likedTracks();
    final now = <String, (String, String)>{};
    for (final t in liked) {
      final identity = identityFor(t);
      if (identity != null) now[t.id] = identity;
    }
    final before = _settings.loadLoved();
    await _settings.saveLoved(now);
    if (before == null || !_settings.connected || !_settings.syncLoves) {
      return;
    }
    final requests = <LoveRequest>[
      for (final e in now.entries)
        if (!before.containsKey(e.key))
          LoveRequest(artist: e.value.$1, title: e.value.$2, love: true),
      for (final e in before.entries)
        if (!now.containsKey(e.key))
          LoveRequest(artist: e.value.$1, title: e.value.$2, love: false),
    ];
    if (requests.isEmpty) return;
    await _settings.saveLoves([..._settings.loadLoves(), ...requests]);
    _publish();
    unawaited(flush());
  }

  Future<void> _flushOnce() async {
    if (_disposed) return;
    final client = _client();
    final key = _settings.sessionKey;
    if (client == null || key == null) return;
    try {
      await _flushScrobbles(client, key);
      await _flushLoves(client, key);
      _retryDelay = retryBase;
      _retryTimer?.cancel();
    } on LastfmException catch (e) {
      if (e.isSessionDead) {
        await _disconnectDead(e);
      } else if (e.isTransient) {
        _scheduleRetry();
      } else {
        Diagnostics.log('lastfm', 'sending paused: ${e.message}');
      }
    } finally {
      client.close();
      _publish();
    }
  }

  /// Sends the queue front to back. Each batch leaves the queue only after
  /// Last.fm accepted it (or refused it for good, which would never change).
  Future<void> _flushScrobbles(LastfmClient client, String key) async {
    while (true) {
      final queue = _settings.loadScrobbles();
      if (queue.isEmpty) return;
      final batch = queue.take(_batch).toList();
      try {
        await client.scrobble(sessionKey: key, items: batch);
      } on LastfmException catch (e) {
        if (e.isSessionDead || e.isTransient || e.code == 26 || e.code == 10) {
          rethrow;
        }
        // Any other refusal would repeat forever: drop this batch.
        Diagnostics.log('lastfm', 'dropped ${batch.length}: ${e.message}');
      }
      await _removeFront(batch.length);
    }
  }

  Future<void> _flushLoves(LastfmClient client, String key) async {
    while (true) {
      final loves = _settings.loadLoves();
      if (loves.isEmpty) return;
      final req = loves.first;
      try {
        if (req.love) {
          await client.love(
            sessionKey: key,
            artist: req.artist,
            title: req.title,
          );
        } else {
          await client.unlove(
            sessionKey: key,
            artist: req.artist,
            title: req.title,
          );
        }
      } on LastfmException catch (e) {
        if (e.isSessionDead || e.isTransient || e.code == 26 || e.code == 10) {
          rethrow;
        }
        Diagnostics.log('lastfm', 'dropped love: ${e.message}');
      }
      await _settings.saveLoves(_settings.loadLoves().skip(1).toList());
    }
  }

  /// Drops the first [count] listens. Enqueue only appends and flushes are
  /// serialised, so the front is still the batch that was sent.
  Future<void> _removeFront(int count) async {
    final rest = _settings.loadScrobbles().skip(count).toList();
    await _settings.saveScrobbles(rest);
    pending.value = rest.length;
  }

  Future<void> _disconnectDead(LastfmException e) async {
    Diagnostics.log('lastfm', 'session ended, disconnecting: ${e.message}');
    _retryTimer?.cancel();
    _retryDelay = retryBase;
    await _settings.clearAccount();
    pending.value = 0;
    _publish();
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (_disposed) return;
    _retryTimer = Timer(_retryDelay, () => unawaited(flush()));
    final doubled = _retryDelay * 2;
    _retryDelay = doubled > retryMax ? retryMax : doubled;
  }

  void _publish() {
    if (_disposed) return;
    pending.value = _settings.loadScrobbles().length;
    revision.value++;
  }
}
