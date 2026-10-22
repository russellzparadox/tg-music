/// Pure sign-in helpers for YouTube Music: cookie parsing and the
/// SAPISIDHASH header. No I/O, so tests can check them against known values.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The origin YouTube Music sends and signs for.
const ytOrigin = 'https://music.youtube.com';

/// Where the sign-in WebView starts. It continues to YouTube Music, and the
/// app reads the cookies once the page reaches music.youtube.com.
const ytSignInUrl =
    'https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fmusic.youtube.com';

/// Cookies that prove a Google sign-in for YouTube Music, in preference order.
/// SAPISID is the one the SAPISIDHASH header is built from when present.
const ytSessionCookieNames = ['SAPISID', '__Secure-3PAPISID'];

/// Parses a `Cookie` header value (`a=b; c=d`) into a map. Parts without `=`
/// or with an empty name are ignored; values may contain `=`.
Map<String, String> parseCookieString(String cookie) {
  final out = <String, String>{};
  for (final part in cookie.split(';')) {
    final eq = part.indexOf('=');
    if (eq <= 0) continue;
    final name = part.substring(0, eq).trim();
    if (name.isEmpty) continue;
    out.putIfAbsent(name, () => part.substring(eq + 1).trim());
  }
  return out;
}

/// The sign-in cookie used for SAPISIDHASH: `SAPISID` or `__Secure-3PAPISID`,
/// with its value, or null when neither is present or the value is empty.
({String name, String value})? sapisidOf(String cookie) {
  final values = parseCookieString(cookie);
  for (final name in ytSessionCookieNames) {
    final value = values[name];
    if (value != null && value.isNotEmpty) return (name: name, value: value);
  }
  return null;
}

/// True when [cookie] holds a Google sign-in for YouTube Music.
bool isSignedInCookie(String cookie) => sapisidOf(cookie) != null;

/// `<ts>_<sha1(ts + " " + SAPISID + " " + origin)>`, the value after
/// `SAPISIDHASH ` in the Authorization header. [timestampSeconds] is Unix time
/// in seconds.
String sapisidHash(
  String sapisid, {
  required int timestampSeconds,
  String origin = ytOrigin,
}) {
  final digest = sha1
      .convert(utf8.encode('$timestampSeconds $sapisid $origin'))
      .toString();
  return '${timestampSeconds}_$digest';
}

/// The headers that make a request as the signed-in user. [cookie] is the full
/// `Cookie` header; [sapisid] signs the request at [timestampSeconds].
Map<String, String> authHeaders({
  required String cookie,
  required String sapisid,
  required int timestampSeconds,
}) => {
  'Cookie': cookie,
  'Authorization':
      'SAPISIDHASH ${sapisidHash(sapisid, timestampSeconds: timestampSeconds)}',
  'X-Goog-AuthUser': '0',
  'X-Origin': ytOrigin,
};

/// What a signed-in request needs: the cookie header and its SAPISID value.
class YtCredentials {
  const YtCredentials({required this.cookie, required this.sapisid});

  final String cookie;
  final String sapisid;

  /// Headers for a request sent at [now]. Never logged.
  Map<String, String> headersAt(DateTime now) => authHeaders(
    cookie: cookie,
    sapisid: sapisid,
    timestampSeconds: now.millisecondsSinceEpoch ~/ 1000,
  );

  /// Builds credentials from a stored cookie string, or null when it is not a
  /// sign-in cookie.
  static YtCredentials? fromCookie(String cookie) {
    final sapisid = sapisidOf(cookie);
    if (sapisid == null) return null;
    return YtCredentials(cookie: cookie, sapisid: sapisid.value);
  }
}

/// Where the InnerTube client gets sign-in headers and reports refusals. The
/// session (see yt_session.dart) implements it.
abstract interface class YtAuthSource {
  /// The credentials to sign requests with, or null when signed out or expired.
  YtCredentials? get credentials;

  /// The server refused a signed request with [statusCode] (401 or 403).
  void onRejected(int statusCode);
}

/// True when [url] is the main YouTube Music page (https, music.youtube.com),
/// where the sign-in cookies are worth reading.
bool isYtMusicUrl(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'music.youtube.com';
}

/// Only web pages may load in the sign-in WebView; `intent:`, `market:` and
/// other schemes are refused.
bool isAllowedSignInNavigation(String url) {
  final scheme = Uri.tryParse(url)?.scheme;
  return scheme == 'http' || scheme == 'https';
}

/// True when [url] is Google's "This browser or app may not be secure" page
/// (accounts.google.com `/signin/rejected` or `/CookieMismatch`). Only the host
/// and path are looked at.
bool isGoogleRejectionUrl(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  if (uri == null || uri.host != 'accounts.google.com') return false;
  final path = uri.path.toLowerCase();
  return path.contains('/signin/rejected') || path.contains('/cookiemismatch');
}

/// Cleans a pasted cookie: trims it, drops a leading `Cookie:` label and
/// joins lines. Returns '' when nothing is left.
String normalizePastedCookie(String input) {
  var text = input.trim();
  if (text.toLowerCase().startsWith('cookie:')) text = text.substring(7);
  return text
      .split(RegExp(r'[\r\n]+'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .join(' ')
      .trim();
}
