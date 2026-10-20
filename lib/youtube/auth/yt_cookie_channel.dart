import 'dart:async';

import 'package:flutter/services.dart';

import '../../core/diagnostics.dart';
import 'yt_session.dart';

/// The Kotlin side of the sign-in cookies (android/.../CookieChannel.kt).
/// Every failure gives '' or nothing, logged, so sign-in never crashes and a
/// native side that never answers cannot hold the app: each call is time-limited.
class YtCookieChannel implements YtWebCookies {
  YtCookieChannel({this.timeout = const Duration(seconds: 5)});

  /// Longest a native call may take before it counts as failed.
  final Duration timeout;

  static const _channel = MethodChannel('com.amirhosin.tg_music/cookies');

  @override
  Future<String> cookiesFor(String url) async {
    try {
      final value = await _channel
          .invokeMethod<String>('getCookies', {'url': url})
          .timeout(timeout);
      return value ?? '';
    } on MissingPluginException {
      return '';
    } on PlatformException catch (e) {
      Diagnostics.log('yt', 'sign-in: cookies not readable (${e.code})');
      return '';
    } on TimeoutException {
      Diagnostics.log('yt', 'sign-in: cookies not readable (no answer)');
      return '';
    } catch (e) {
      Diagnostics.log('yt', 'sign-in: cookies not readable (${e.runtimeType})');
      return '';
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clearCookies').timeout(timeout);
    } on MissingPluginException {
      // No native side (tests, desktop): nothing to clear.
    } on PlatformException catch (e) {
      Diagnostics.log('yt', 'sign-out: WebView cookies not cleared (${e.code})');
    } on TimeoutException {
      Diagnostics.log('yt', 'sign-out: WebView cookies not cleared (no answer)');
    } catch (e) {
      Diagnostics.log('yt', 'sign-out: WebView cookies not cleared (${e.runtimeType})');
    }
  }
}
