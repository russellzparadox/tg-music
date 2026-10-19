import 'dart:async';

import 'package:flutter/services.dart';

/// Whether the phone has an internet connection, from the Android side
/// (NetworkChannel.kt). It does not depend on TDLib, so the app knows it is
/// offline even with Telegram turned off.
///
/// Where there is no native side (widget tests, other platforms) the phone
/// counts as online, so a missing channel never blocks the app.
class NetworkStatus {
  NetworkStatus({MethodChannel? method, EventChannel? events})
    : _method = method ?? const MethodChannel(methodChannelName),
      _events = events ?? const EventChannel(eventChannelName);

  static const methodChannelName = 'com.amirhosin.tg_music/network';
  static const eventChannelName = 'com.amirhosin.tg_music/network/events';

  final MethodChannel _method;
  final EventChannel _events;

  /// The current state, or null where there is no native side. Never throws.
  Future<bool?> current() async {
    try {
      return await _method.invokeMethod<bool>('isOnline');
    } catch (_) {
      return null;
    }
  }

  /// Each change of the state. Listen only after [current] answered, so a
  /// missing native side never reaches the event channel.
  Stream<bool> get changes {
    try {
      return _events
          .receiveBroadcastStream()
          .where((e) => e is bool)
          .cast<bool>()
          .handleError((Object _) {});
    } catch (_) {
      return const Stream<bool>.empty();
    }
  }
}
