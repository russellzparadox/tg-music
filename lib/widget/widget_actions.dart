import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../player/player_service.dart';

/// Handles the home-widget buttons that media-button broadcasts cannot do:
/// favourite, shuffle, repeat and jumping to an "Up Next" song.
///
/// Kotlin's WidgetActionReceiver (see WidgetActionChannel.kt) receives the
/// widget's PendingIntent and calls this channel. If the app process is not
/// running there is no channel, and the receiver opens the app instead.
class WidgetActions {
  WidgetActions(
    this.player, {
    required this.toggleFavorite,
    MethodChannel? channel,
    bool? enabled,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _enabled = enabled ?? (!kIsWeb && Platform.isAndroid);

  static const channelName = 'com.amirhosin.tg_music/widget';

  final PlayerService player;

  /// Flips the favourite flag of the song (the Liked songs playlist).
  final Future<void> Function(Track track) toggleFavorite;
  final MethodChannel _channel;
  final bool _enabled;

  void start() {
    if (!_enabled) return;
    _channel.setMethodCallHandler(_onCall);
  }

  void dispose() {
    if (!_enabled) return;
    _channel.setMethodCallHandler(null);
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'action') throw MissingPluginException();
    final args = call.arguments;
    final map = args is Map ? args : const {};
    return handle(
      map['action'] as String? ?? '',
      trackId: map['trackId'] as String?,
    );
  }

  /// Runs one widget action. Returns true when it did something.
  @visibleForTesting
  Future<bool> handle(String action, {String? trackId}) async {
    try {
      final snap = player.snapshot;
      switch (action) {
        case 'favorite':
          final t = snap.current;
          if (t == null) return false;
          await toggleFavorite(t);
          return true;
        case 'shuffle':
          if (snap.current == null) return false;
          player.setShuffle(!snap.shuffle);
          return true;
        case 'repeat':
          if (snap.current == null) return false;
          player.cycleRepeat();
          return true;
        case 'jump':
          if (trackId == null) return false;
          // The queue may have moved on since the widget was drawn: go by id.
          final i = snap.queue.indexWhere((t) => t.id == trackId);
          if (i < 0) return false;
          await player.skipTo(i);
          return true;
      }
    } catch (e) {
      Diagnostics.log('widget', 'action $action failed: $e');
    }
    return false;
  }
}
