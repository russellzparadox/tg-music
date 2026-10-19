import 'package:flutter/services.dart';

/// Keeps the phone's screen awake through the Android activity window
/// (FLAG_KEEP_SCREEN_ON), via the `com.amirhosin.tg_music/screen` channel
/// implemented in MainActivity.kt.
///
/// Where there is no native side (widget tests, other platforms) the call is
/// a no-op: a missing channel never throws.
class KeepScreenOn {
  KeepScreenOn({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'com.amirhosin.tg_music/screen';

  final MethodChannel _channel;

  /// Sets or clears the keep-on flag. Never throws.
  Future<void> setKeepOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setKeepOn', on);
    } catch (_) {
      // No native handler here: nothing to keep awake.
    }
  }
}
