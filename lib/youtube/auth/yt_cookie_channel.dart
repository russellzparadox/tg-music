import 'package:flutter/services.dart';

import '../../core/diagnostics.dart';
import 'yt_session.dart';

/// The Kotlin side of the sign-in cookies (android/.../CookieChannel.kt).
/// Every failure gives '' or nothing, logged, so sign-in never crashes.
class YtCookieChannel implements YtWebCookies {
  static const _channel = MethodChannel('com.amirhosin.tg_music/cookies');

  @override
  Future<String> cookiesFor(String url) async {
    try {
      return await _channel.invokeMethod<String>('getCookies', {'url': url}) ??
          '';
    } on MissingPluginException {
      return '';
    } on PlatformException catch (e) {
      Diagnostics.log('yt', 'sign-in: cookies not readable (${e.code})');
      return '';
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clearCookies');
    } on MissingPluginException {
      // No native side (tests, desktop): nothing to clear.
    } on PlatformException catch (e) {
      Diagnostics.log('yt', 'sign-out: WebView cookies not cleared (${e.code})');
    }
  }
}
