import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../player/player_service.dart';

/// Keeps the home-screen widget in step with playback (feature H).
///
/// Only writes when the visible state changes (track, playing flag or cover),
/// so the 200 ms position ticks do not hit the widget. Buttons on the widget
/// are not handled here: they send media-button broadcasts to audio_service,
/// which drives the same handler as the notification.
class WidgetBridge {
  WidgetBridge(this.player, {WidgetData? sink, bool? enabled})
      : sink = sink ?? const WidgetData(),
        _enabled = enabled ?? (!kIsWeb && Platform.isAndroid);

  /// Qualified name of the native provider in MusicWidgetProvider.kt.
  static const androidProvider = 'com.amirhosin.tg_music.MusicWidgetProvider';

  final PlayerService player;
  final WidgetData sink;
  final bool _enabled;

  StreamSubscription<PlayerSnapshot>? _sub;
  String? _lastKey;
  // Until a real track has been shown, an idle snapshot writes nothing: the
  // widget keeps whatever the native side displays by default.
  bool _hasShownTrack = false;
  bool _disposed = false;
  // Writes are serialised so an older write can never land after a newer one.
  Future<void> _queue = Future<void>.value();

  Future<void> start() async {
    if (!_enabled || _sub != null || _disposed) return;
    Diagnostics.log(
      'widget',
      'home widget buttons need the playback notification; if the app was closed they do nothing',
    );
    _sub = player.snapshots.listen(
      _onSnapshot,
      onError: (Object e) => Diagnostics.log('widget', 'snapshot stream failed: $e'),
    );
  }

  Future<void> dispose() async {
    _disposed = true;
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  void _onSnapshot(PlayerSnapshot s) {
    final t = s.current;
    if (t == null && !_hasShownTrack) return;
    final key = '${t?.id}|${s.playing}|${t?.coverPath}';
    if (key == _lastKey) return;
    _lastKey = key;
    if (t != null) _hasShownTrack = true;
    _queue = _queue.then((_) => _push(t, s.playing));
  }

  Future<void> _push(Track? t, bool playing) async {
    if (_disposed) return;
    try {
      await sink.save(
        title: t?.title ?? 'TG Music',
        artist: t?.artist ?? 'Nothing playing',
        cover: t?.coverPath ?? '',
        playing: playing,
      );
    } catch (_) {
      // No widget placed, or the plugin is not ready: not an error for the user.
    }
  }
}

/// Thin wrapper over [HomeWidget] so tests can record what would be written.
class WidgetData {
  const WidgetData();

  /// Writes the four keys the native provider reads, then asks it to redraw.
  Future<void> save({
    required String title,
    required String artist,
    required String cover,
    required bool playing,
  }) async {
    await HomeWidget.saveWidgetData<String>('title', title);
    await HomeWidget.saveWidgetData<String>('artist', artist);
    await HomeWidget.saveWidgetData<String>('cover', cover);
    await HomeWidget.saveWidgetData<bool>('playing', playing);
    await HomeWidget.updateWidget(
      qualifiedAndroidName: WidgetBridge.androidProvider,
    );
  }
}
