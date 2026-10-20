import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:http/http.dart' as http;

import '../../core/diagnostics.dart';
import '../auth/yt_auth.dart';

/// A YouTube Music call that failed. [message] is already friendly to show.
class YtException implements Exception {
  const YtException(
    this.message, {
    this.statusCode,
    this.retryable = false,
    this.network = false,
  });

  final String message;

  /// The HTTP status, or null when no answer arrived.
  final int? statusCode;

  /// Trying again later might work (rate limit, server trouble, network).
  final bool retryable;

  /// No real answer arrived: offline, DNS, TLS or timeout.
  final bool network;

  @override
  String toString() => message;
}

/// Friendly texts for [YtException], shared by the client and the API.
abstract final class YtMessages {
  static const offline =
      'Could not reach YouTube Music. Check your connection.';
  static const timeout = 'YouTube Music took too long to answer. Try again.';
  static const rateLimited =
      'YouTube Music is limiting requests right now. Try again in a minute.';
  static const serverTrouble =
      'YouTube Music is having trouble right now. Try again later.';
  static const refused = 'YouTube Music refused this request.';
  static const notFound = 'That YouTube Music page is no longer available.';
  static const unreadable =
      'YouTube Music sent a response the app could not read.';
  static const signInExpired =
      'Your YouTube Music sign-in has expired. Sign in again in Settings.';
  static const signInNeeded =
      'Sign in to YouTube Music to use this.';

  static String forStatus(int code) => switch (code) {
    403 => refused,
    404 => notFound,
    429 => rateLimited,
    >= 500 => serverTrouble,
    _ => 'YouTube Music returned an unexpected response ($code).',
  };
}

/// Language and region sent as `context.client.hl` / `gl`.
class YtLocale {
  const YtLocale({this.hl = 'en', this.gl = 'US'});

  static const fallback = YtLocale();

  final String hl;
  final String gl;

  /// The device locale (`fa_IR` gives hl `fa`, gl `IR`), or [fallback].
  factory YtLocale.fromDevice() {
    try {
      final locale = PlatformDispatcher.instance.locale;
      final language = locale.languageCode;
      final country = locale.countryCode;
      return YtLocale(
        hl: language.isEmpty ? 'en' : language,
        gl: (country == null || country.isEmpty) ? 'US' : country,
      );
    } catch (_) {
      return fallback;
    }
  }
}

/// One InnerTube client identity: the `context.client` block, the numeric
/// `X-YouTube-Client-Name` header and the User-Agent.
class YtClientConfig {
  const YtClientConfig({
    required this.name,
    required this.version,
    required this.clientId,
    required this.userAgent,
    this.device = const {},
  });

  /// `clientName` in the context, e.g. `WEB_REMIX`.
  final String name;

  /// `clientVersion` in the context.
  final String version;

  /// Numeric id for the `X-YouTube-Client-Name` header.
  final int clientId;
  final String userAgent;

  /// Extra `context.client` fields (platform, osName, deviceModel, ...).
  final Map<String, Object> device;

  /// A fresh `context` map for [locale].
  Map<String, dynamic> contextFor(YtLocale locale) => {
    'client': <String, dynamic>{
      'clientName': name,
      'clientVersion': version,
      ...device,
      'hl': locale.hl,
      'gl': locale.gl,
    },
    'user': {'lockedSafetyMode': false},
  };
}

/// The public API key the web clients send as `?key=` (the same one
/// youtube_explode_dart sends to music.youtube.com). It identifies the client;
/// it is not a secret, but it is never logged.
const webRemixKey = 'AIzaSyAOghZGza2MQSZkY_zfZ370N-PUdXEo8AI';

/// The InnerTube clients this app uses. Versions are constants to update when
/// YouTube moves on; see docs/YTMUSIC_SPEC.md.
abstract final class YtClients {
  /// Search, browse, next and suggestions.
  static const webRemix = YtClientConfig(
    name: 'WEB_REMIX',
    version: '1.20251020.01.00',
    clientId: 67,
    userAgent:
        'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/134.0.0.0 Safari/537.36',
    device: {'platform': 'DESKTOP'},
  );

  /// Player: returns direct (unciphered) audio URLs for most videos.
  static const androidVr = YtClientConfig(
    name: 'ANDROID_VR',
    version: '1.65.10',
    clientId: 28,
    userAgent:
        'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android '
        '12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
    device: {
      'platform': 'MOBILE',
      'deviceMake': 'Oculus',
      'deviceModel': 'Quest 3',
      'osName': 'Android',
      'osVersion': '12L',
      'androidSdkVersion': 32,
    },
  );

  /// Player fallback when ANDROID_VR gives no direct URL.
  static const ios = YtClientConfig(
    name: 'IOS',
    version: '20.03.02',
    clientId: 5,
    userAgent:
        'com.google.ios.youtube/20.03.02 (iPhone16,2; U; CPU iOS 18_2_1 like '
        'Mac OS X;)',
    device: {
      'platform': 'MOBILE',
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
      'osName': 'iPhone',
      'osVersion': '18.2.1.22C161',
    },
  );
}

/// The JSON body sent for [body] with [client]: `{"context": ..., ...body}`.
/// Pure, so tests can compare it with golden files.
Map<String, dynamic> buildInnertubeBody({
  required YtClientConfig client,
  required YtLocale locale,
  required Map<String, dynamic> body,
}) => {'context': client.contextFor(locale), ...body};

/// The headers sent with every InnerTube request from [client].
Map<String, String> innertubeHeaders(YtClientConfig client) => {
  'Content-Type': 'application/json; charset=UTF-8',
  'User-Agent': client.userAgent,
  'X-Goog-Api-Format-Version': '1',
  'X-YouTube-Client-Name': '${client.clientId}',
  'X-YouTube-Client-Version': client.version,
  'Origin': 'https://music.youtube.com',
  'Referer': 'https://music.youtube.com/',
};

/// Low-level POST client for the InnerTube API.
///
/// Every call is a JSON POST with a `context.client` block. Returns the decoded
/// JSON object. Throws [YtException] with a friendly message on any failure.
/// Retries once on a 5xx answer. Keeps at least [minInterval] between calls so
/// a burst of UI actions does not hammer YouTube.
/// The real HTTP client. Under `flutter test` it refuses to exist: a test that
/// needs InnerTube passes its own [http.Client] (a fake) instead, so no test
/// can reach YouTube by accident.
http.Client _defaultHttpClient() {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    throw StateError(
      'The real InnertubeClient was built in a test. Pass an http.Client '
      'fake, or override ytApiProvider with a fake API.',
    );
  }
  return http.Client();
}

class InnertubeClient {
  InnertubeClient({
    http.Client? httpClient,
    this.locale = YtLocale.fallback,
    this.baseUrl = 'https://music.youtube.com/youtubei/v1/',
    this.timeout = const Duration(seconds: 15),
    this.retryDelay = const Duration(milliseconds: 700),
    this.minInterval = const Duration(milliseconds: 120),
    Future<void> Function(Duration)? sleep,
    this.auth,
  }) : _http = httpClient ?? _defaultHttpClient(),
       _ownsHttp = httpClient == null,
       _sleep = sleep ?? Future<void>.delayed;

  final http.Client _http;
  final bool _ownsHttp;
  final Future<void> Function(Duration) _sleep;

  final YtLocale locale;

  /// Base URL with a trailing slash; the endpoint name is appended.
  final String baseUrl;
  final Duration timeout;
  final Duration retryDelay;
  final Duration minInterval;

  DateTime? _nextSlot;

  /// Signs requests when a session is stored (see yt_session.dart). Null for
  /// the anonymous client; tests pass a fake.
  YtAuthSource? auth;

  /// POSTs [body] to `<baseUrl><endpoint>?prettyPrint=false` and returns the
  /// decoded JSON object.
  Future<Map<String, dynamic>> post(
    String endpoint,
    Map<String, dynamic> body, {
    YtClientConfig client = YtClients.webRemix,
  }) async {
    final uri = Uri.parse('$baseUrl$endpoint').replace(
      queryParameters: {'key': webRemixKey, 'prettyPrint': 'false'},
    );
    final payload = jsonEncode(
      buildInnertubeBody(client: client, locale: locale, body: body),
    );
    final headers = innertubeHeaders(client);
    // Signed in: add the cookie and SAPISIDHASH. Anonymous calls send neither.
    final creds = auth?.credentials;
    if (creds != null) headers.addAll(creds.headersAt(DateTime.now()));

    for (var attempt = 1; ; attempt++) {
      await _pace();
      final tag = '$endpoint (${client.name})';
      Diagnostics.log(
        'yt',
        'request $tag attempt $attempt${creds != null ? ', signed in' : ''}',
      );
      final clock = Stopwatch()..start();
      final http.Response response;
      try {
        response = await _http
            .post(uri, headers: headers, body: payload)
            .timeout(timeout);
      } on TimeoutException {
        Diagnostics.log('yt', '$tag: timed out after ${clock.elapsedMilliseconds} ms');
        throw const YtException(
          YtMessages.timeout,
          network: true,
          retryable: true,
        );
      } catch (e) {
        if (e is YtException) rethrow;
        // The error text may carry the request URL: keep only its type.
        Diagnostics.log(
          'yt',
          '$tag: network error ${e.runtimeType} after ${clock.elapsedMilliseconds} ms',
        );
        throw const YtException(
          YtMessages.offline,
          network: true,
          retryable: true,
        );
      }

      final code = response.statusCode;
      Diagnostics.log(
        'yt',
        '$tag: HTTP $code in ${clock.elapsedMilliseconds} ms, '
        '${response.bodyBytes.length} bytes',
      );
      if (code >= 500 && attempt == 1) {
        await _sleep(retryDelay);
        continue;
      }
      if (code < 200 || code >= 300) {
        if (creds != null && (code == 401 || code == 403)) {
          auth?.onRejected(code);
          throw YtException(
            YtMessages.signInExpired,
            statusCode: code,
          );
        }
        throw YtException(
          YtMessages.forStatus(code),
          statusCode: code,
          retryable: code == 429 || code >= 500,
        );
      }
      return _decode(response, tag);
    }
  }

  /// Releases the HTTP client if this instance created it.
  void close() {
    if (_ownsHttp) _http.close();
  }

  /// Reserves the next send slot so calls are at least [minInterval] apart.
  Future<void> _pace() async {
    if (minInterval == Duration.zero) return;
    final now = DateTime.now();
    final slot = _nextSlot;
    final start = (slot == null || slot.isBefore(now)) ? now : slot;
    _nextSlot = start.add(minInterval);
    final wait = start.difference(now);
    if (wait > Duration.zero) await _sleep(wait);
  }

  Map<String, dynamic> _decode(http.Response response, String tag) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
      Diagnostics.log('yt', '$tag: answer is not a JSON object');
    } catch (e) {
      Diagnostics.log('yt', '$tag: unreadable JSON (${e.runtimeType})');
    }
    throw const YtException(YtMessages.unreadable);
  }
}
