import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'lastfm_config.dart';
import 'scrobble_models.dart';

/// Last.fm state kept in shared preferences. The password is never stored:
/// only the session key and the username are.
class LastfmSettings {
  LastfmSettings(this._prefs);

  final SharedPreferences _prefs;

  static const _sessionKey = 'lastfm.sessionKey';
  static const _username = 'lastfm.username';
  static const _customKey = 'lastfm.apiKey';
  static const _customSecret = 'lastfm.apiSecret';
  static const _scrobbleOn = 'lastfm.scrobble';
  static const _nowPlayingOn = 'lastfm.nowPlaying';
  static const _syncLovesOn = 'lastfm.syncLoves';
  static const _scrobbleQueue = 'lastfm.queue';
  static const _loveQueue = 'lastfm.loveQueue';
  static const _lovedSnapshot = 'lastfm.loved';

  /// Oldest listens are dropped past this, so an offline month cannot grow
  /// the preferences without limit.
  static const int maxQueuedScrobbles = 2000;

  String? get sessionKey => _text(_sessionKey);
  String? get username => _text(_username);
  bool get connected => sessionKey != null;

  LastfmKeys get keys => LastfmKeys.resolve(
    customKey: _prefs.getString(_customKey),
    customSecret: _prefs.getString(_customSecret),
  );

  String get customKey => _prefs.getString(_customKey) ?? '';
  String get customSecret => _prefs.getString(_customSecret) ?? '';

  bool get scrobbling => _prefs.getBool(_scrobbleOn) ?? true;
  bool get nowPlaying => _prefs.getBool(_nowPlayingOn) ?? true;
  bool get syncLoves => _prefs.getBool(_syncLovesOn) ?? false;

  Future<void> saveSession({
    required String username,
    required String sessionKey,
  }) async {
    await _prefs.setString(_username, username);
    await _prefs.setString(_sessionKey, sessionKey);
  }

  /// Forgets the account and everything queued for it.
  Future<void> clearAccount() async {
    await _prefs.remove(_username);
    await _prefs.remove(_sessionKey);
    await _prefs.remove(_scrobbleQueue);
    await _prefs.remove(_loveQueue);
    await _prefs.remove(_lovedSnapshot);
  }

  Future<void> saveCustomKeys(String key, String secret) async {
    await _prefs.setString(_customKey, key.trim());
    await _prefs.setString(_customSecret, secret.trim());
  }

  Future<void> setScrobbling(bool on) => _prefs.setBool(_scrobbleOn, on);
  Future<void> setNowPlaying(bool on) => _prefs.setBool(_nowPlayingOn, on);
  Future<void> setSyncLoves(bool on) => _prefs.setBool(_syncLovesOn, on);

  List<PendingScrobble> loadScrobbles() => [
    for (final row in _list(_scrobbleQueue))
      PendingScrobble.fromJson(row as Map<String, dynamic>),
  ];

  Future<void> saveScrobbles(List<PendingScrobble> items) {
    final kept = items.length > maxQueuedScrobbles
        ? items.sublist(items.length - maxQueuedScrobbles)
        : items;
    return _writeList(_scrobbleQueue, [for (final s in kept) s.toJson()]);
  }

  List<LoveRequest> loadLoves() => [
    for (final row in _list(_loveQueue))
      LoveRequest.fromJson(row as Map<String, dynamic>),
  ];

  Future<void> saveLoves(List<LoveRequest> items) =>
      _writeList(_loveQueue, [for (final l in items) l.toJson()]);

  /// Liked songs seen at the last check, by track id as (artist, title).
  /// Null until the first check, so existing likes are not sent.
  Map<String, (String, String)>? loadLoved() {
    final raw = _prefs.getString(_lovedSnapshot);
    if (raw == null) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in map.entries)
          e.key: (
            (e.value as List)[0] as String,
            (e.value as List)[1] as String,
          ),
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLoved(Map<String, (String, String)> loved) =>
      _prefs.setString(
        _lovedSnapshot,
        jsonEncode({
          for (final e in loved.entries) e.key: [e.value.$1, e.value.$2],
        }),
      );

  String? _text(String key) {
    final v = _prefs.getString(key);
    return v == null || v.isEmpty ? null : v;
  }

  List<dynamic> _list(String key) {
    final raw = _prefs.getString(key);
    if (raw == null) return const [];
    try {
      return jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _writeList(String key, List<Object?> rows) => rows.isEmpty
      ? _prefs.remove(key)
      : _prefs.setString(key, jsonEncode(rows));
}
