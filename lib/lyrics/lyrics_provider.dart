import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/models/track.dart';
import 'lrclib_client.dart' show LrclibHttpResponse;

/// What one provider found for a track. Text fields are null when empty.
class LyricsResult {
  const LyricsResult({this.synced, this.plain, this.instrumental = false});

  /// LRC text with `[mm:ss.xx]` stamps.
  final String? synced;
  final String? plain;
  final bool instrumental;

  bool get hasText =>
      instrumental ||
      (synced != null && synced!.trim().isNotEmpty) ||
      (plain != null && plain!.trim().isNotEmpty);
}

/// A provider could not be reached, timed out, was blocked or sent something
/// unreadable. Callers move on to the next provider; this is never a "no
/// lyrics" answer and is never cached as one.
class ProviderUnavailableException implements Exception {
  const ProviderUnavailableException(this.cause);
  final Object cause;

  @override
  String toString() => 'ProviderUnavailableException: $cause';
}

/// A source of lyrics. [fetch] returns null when the provider has nothing
/// that matches the track, and throws [ProviderUnavailableException] when it
/// could not be asked.
abstract class LyricsProvider {
  const LyricsProvider();

  /// Stable key stored in settings and in the lyrics cache `source` column.
  String get id;

  /// Shown to the user.
  String get displayName;

  /// Whether this provider can return time-stamped (LRC) lyrics.
  bool get returnsSynced;

  Future<LyricsResult?> fetch(
    Track track, {
    Duration timeout = const Duration(seconds: 10),
  });
}

/// Static facts about the known providers, usable without building them (the
/// settings screen and the lyrics screen only need names).
class LyricsProviderInfo {
  const LyricsProviderInfo(this.id, this.name, this.synced, this.blurb);

  final String id;
  final String name;
  final bool synced;
  final String blurb;

  static const lrclib = LyricsProviderInfo(
      'lrclib', 'LRCLIB', true, 'Open synced lyrics database');
  static const netease = LyricsProviderInfo(
      'netease', 'NetEase', true, 'NetEase Cloud Music, synced');
  static const qq = LyricsProviderInfo(
      'qqmusic', 'QQ Music', true, 'Tencent QQ Music, synced');
  static const ovh = LyricsProviderInfo(
      'ovh', 'lyrics.ovh', false, 'Plain text only, no timing');

  /// Default order.
  static const List<LyricsProviderInfo> all = [lrclib, netease, qq, ovh];

  static LyricsProviderInfo? byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Human label for a cache `source` value ('embedded', 'lrclib', ...).
  static String labelFor(String source) {
    if (source == 'embedded') return 'file tags';
    return byId(source)?.name ?? source;
  }
}

/// Performs a GET. Injected in tests so nothing touches the network.
typedef LyricsHttpGet = Future<LrclibHttpResponse> Function(
  Uri uri,
  Map<String, String> headers,
);

const String _browserUa =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/124.0 Mobile Safari/537.36';

/// The real GET used by the no-key providers.
Future<LrclibHttpResponse> defaultLyricsHttpGet(
  Uri uri,
  Map<String, String> headers,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = _browserUa;
  try {
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json, */*');
    headers.forEach(request.headers.set);
    final response = await request.close();
    final body = await response
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    return LrclibHttpResponse(response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

/// GET with the failure mapping every provider shares: socket, TLS, timeout
/// and protocol errors, 5xx, 403 and 429 (blocked or rate limited) all become
/// [ProviderUnavailableException]. A 404 comes back as a normal response.
Future<LrclibHttpResponse> providerGet(
  LyricsHttpGet get,
  Uri uri, {
  Map<String, String> headers = const {},
  required Duration timeout,
}) async {
  try {
    final res = await get(uri, headers).timeout(timeout);
    final code = res.statusCode;
    if (code >= 500 || code == 403 || code == 429 || code == 401) {
      throw ProviderUnavailableException('HTTP $code from ${uri.host}');
    }
    return res;
  } on ProviderUnavailableException {
    rethrow;
  } on TimeoutException catch (e) {
    throw ProviderUnavailableException(e);
  } catch (e) {
    throw ProviderUnavailableException(e);
  }
}

/// Decodes a JSON object body, or throws [ProviderUnavailableException] (an
/// HTML error page from a captive portal is a failure, not a miss).
Map<String, Object?> decodeJsonObject(String body) {
  try {
    final v = jsonDecode(body);
    if (v is Map<String, Object?>) return v;
  } on FormatException {
    // Fall through.
  }
  throw const ProviderUnavailableException('unreadable response');
}
