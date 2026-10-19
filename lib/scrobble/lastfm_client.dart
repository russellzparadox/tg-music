import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'lastfm_config.dart';
import 'scrobble_models.dart';

/// A Last.fm call that failed. [message] is already friendly to show.
class LastfmException implements Exception {
  const LastfmException(this.message, {this.code, this.network = false});

  final String message;

  /// Last.fm's error code, or null for network and server failures.
  final int? code;

  /// True when the request never got a real answer.
  final bool network;

  /// The session key is no longer valid: the account must connect again.
  bool get isSessionDead => code == 9;

  /// Worth retrying later without changing anything.
  bool get isTransient => network || code == 11 || code == 16 || code == 29;

  @override
  String toString() => message;
}

/// Friendly text for a Last.fm error code.
String lastfmErrorMessage(int code, [String? fallback]) => switch (code) {
  4 => 'Wrong username or password.',
  9 => 'Your Last.fm session has ended. Connect again.',
  10 => 'The Last.fm API key is not valid.',
  26 =>
    'This Last.fm API key has been suspended. Use your own key in Settings.',
  29 => 'Last.fm is limiting requests for now. Trying again later.',
  _ =>
    fallback?.isNotEmpty == true
        ? fallback!
        : 'Last.fm returned an error ($code).',
};

/// api_sig: every parameter except format and callback, sorted by name,
/// written as name+value, with the shared secret appended; then MD5 hex.
String lastfmApiSignature(Map<String, String> params, String secret) {
  final names = params.keys.where((k) => k != 'format' && k != 'callback');
  final sorted = names.toList()..sort();
  final buffer = StringBuffer();
  for (final name in sorted) {
    buffer
      ..write(name)
      ..write(params[name]);
  }
  buffer.write(secret);
  return md5.convert(utf8.encode(buffer.toString())).toString();
}

class LastfmSession {
  const LastfmSession({required this.name, required this.key});

  final String name;
  final String key;
}

/// Minimal Last.fm API 2.0 client. Every call is a signed POST.
class LastfmClient {
  LastfmClient({
    required this.keys,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
  }) : _http = httpClient ?? http.Client(),
       _ownsHttp = httpClient == null;

  static final Uri endpoint = Uri.parse('https://ws.audioscrobbler.com/2.0/');

  /// Largest batch track.scrobble accepts.
  static const int maxScrobbleBatch = 50;

  final LastfmKeys keys;
  final Duration timeout;
  final http.Client _http;
  final bool _ownsHttp;

  /// Closes the HTTP client when this client created it.
  void close() {
    if (_ownsHttp) _http.close();
  }

  /// Exchanges the username and password for a session key. The password is
  /// used for this call only and is never stored.
  Future<LastfmSession> getMobileSession({
    required String username,
    required String password,
  }) async {
    final body = await _post({
      'method': 'auth.getMobileSession',
      'username': username,
      'password': password,
    });
    final session = body['session'];
    if (session is! Map || session['key'] is! String) {
      throw const LastfmException('Last.fm sent an unexpected reply.');
    }
    return LastfmSession(
      name: session['name'] as String? ?? username,
      key: session['key'] as String,
    );
  }

  Future<void> updateNowPlaying({
    required String sessionKey,
    required ScrobbleInfo info,
  }) async {
    await _post({
      'method': 'track.updateNowPlaying',
      'sk': sessionKey,
      'artist': info.artist,
      'track': info.title,
      if (info.album != null) 'album': info.album!,
      if (info.duration.inSeconds > 0) 'duration': '${info.duration.inSeconds}',
    });
  }

  /// Sends up to [maxScrobbleBatch] listens in one call.
  Future<void> scrobble({
    required String sessionKey,
    required List<PendingScrobble> items,
  }) async {
    if (items.isEmpty || items.length > maxScrobbleBatch) {
      throw RangeError.range(items.length, 1, maxScrobbleBatch, 'items');
    }
    final params = <String, String>{
      'method': 'track.scrobble',
      'sk': sessionKey,
    };
    for (var i = 0; i < items.length; i++) {
      final s = items[i];
      params['artist[$i]'] = s.artist;
      params['track[$i]'] = s.title;
      params['timestamp[$i]'] = '${s.timestamp}';
      if (s.album != null) params['album[$i]'] = s.album!;
      if (s.duration > 0) params['duration[$i]'] = '${s.duration}';
    }
    await _post(params);
  }

  Future<void> love({
    required String sessionKey,
    required String artist,
    required String title,
  }) async {
    await _post({
      'method': 'track.love',
      'sk': sessionKey,
      'artist': artist,
      'track': title,
    });
  }

  Future<void> unlove({
    required String sessionKey,
    required String artist,
    required String title,
  }) async {
    await _post({
      'method': 'track.unlove',
      'sk': sessionKey,
      'artist': artist,
      'track': title,
    });
  }

  Future<Map<String, dynamic>> _post(Map<String, String> params) async {
    final signed = <String, String>{...params, 'api_key': keys.apiKey};
    signed['api_sig'] = lastfmApiSignature(signed, keys.apiSecret);
    signed['format'] = 'json';

    final http.Response res;
    try {
      res = await _http.post(endpoint, body: signed).timeout(timeout);
    } on TimeoutException {
      throw const LastfmException(
        'Last.fm took too long to answer.',
        network: true,
      );
    } catch (_) {
      throw const LastfmException(
        "Couldn't reach Last.fm. Check your connection.",
        network: true,
      );
    }

    Object? decoded;
    try {
      decoded = jsonDecode(res.body);
    } catch (_) {
      decoded = null;
    }
    if (decoded is Map<String, dynamic>) {
      final error = decoded['error'];
      if (error is num) {
        final code = error.toInt();
        throw LastfmException(
          lastfmErrorMessage(code, decoded['message'] as String?),
          code: code,
        );
      }
    }
    if (res.statusCode >= 500 || decoded is! Map<String, dynamic>) {
      throw const LastfmException(
        'Last.fm is not available right now.',
        network: true,
      );
    }
    return decoded;
  }
}
