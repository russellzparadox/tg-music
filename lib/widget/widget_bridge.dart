import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../player/player_service.dart';

/// Keeps the home-screen widget in step with playback (feature H).
///
/// The widget is drawn natively (MusicWidgetProvider.kt) from a handful of
/// SharedPreferences keys written here through home_widget. Nothing ticks per
/// second: the position is written as a (position, timestamp) pair and the
/// native side works out the progress at draw time, with a live Chronometer
/// for the elapsed time. A write happens when something visible changes (track,
/// play/pause, shuffle, repeat, favourite, style, up-next list), when the user
/// seeks, and as a heartbeat every [heartbeat] while playing so the progress
/// bar catches up.
///
/// Buttons on the widget are not handled here: prev/play/next send
/// media-button broadcasts to audio_service, the rest go through
/// widget_actions.dart.
class WidgetBridge {
  WidgetBridge(
    this.player, {
    WidgetData? sink,
    bool? enabled,
    DateTime Function()? now,
    this.favoriteLookup,
    this.libraryChanges,
  }) : sink = sink ?? const WidgetData(),
       _enabled = enabled ?? (!kIsWeb && Platform.isAndroid),
       _now = now ?? DateTime.now;

  /// Qualified name of the native provider in MusicWidgetProvider.kt.
  static const androidProvider = 'com.amirhosin.tg_music.MusicWidgetProvider';

  /// While playing, the position is re-written at most this often.
  static const heartbeat = Duration(seconds: 20);

  /// A position further than this from where playback should be (from the last
  /// write) counts as a seek and is written.
  static const seekTolerance = Duration(seconds: 3);

  /// Seek writes are at least this far apart while the user scrubs.
  static const seekGap = Duration(seconds: 1);

  /// How many "Up Next" rows the large widget shows.
  static const upNextCount = 3;

  final PlayerService player;
  final WidgetData sink;
  final bool _enabled;
  final DateTime Function() _now;

  /// Reads the stored favourite flag of a song (the queue copy can be stale).
  final Future<bool> Function(String trackId)? favoriteLookup;
  final Stream<void>? libraryChanges;

  StreamSubscription<PlayerSnapshot>? _sub;
  StreamSubscription<void>? _changesSub;
  PlayerSnapshot? _lastSnapshot;
  String? _lastKey;
  int _lastPosMs = 0;
  bool _lastPlaying = false;
  DateTime? _lastWriteAt;
  // Until a real track has been shown, an idle snapshot writes nothing: the
  // widget keeps whatever the native side displays by default.
  bool _hasShownTrack = false;
  bool _disposed = false;
  String _style = 'apple';
  String _theme = 'system';
  // ARGB accents for the widget (light, dark); 0 keeps the widget's own.
  int _accentLight = 0;
  int _accentDark = 0;
  String? _favId;
  bool? _favorite;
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
      onError: (Object e) =>
          Diagnostics.log('widget', 'snapshot stream failed: $e'),
    );
    _changesSub = libraryChanges?.listen((_) => _refreshFavorite());
  }

  Future<void> dispose() async {
    _disposed = true;
    final sub = _sub;
    final changes = _changesSub;
    _sub = null;
    _changesSub = null;
    await sub?.cancel();
    await changes?.cancel();
  }

  /// Tells the widget which look to use: the app style ('apple' | 'material'),
  /// the theme mode ('system' | 'light' | 'dark') and the accent colours (ARGB,
  /// 0 for the widget's own). Written at once.
  void setAppearance({
    required String style,
    required String theme,
    int accentLight = 0,
    int accentDark = 0,
  }) {
    if (!_enabled || _disposed) return;
    if (style == _style &&
        theme == _theme &&
        accentLight == _accentLight &&
        accentDark == _accentDark &&
        _lastKey != null) {
      return;
    }
    _style = style;
    _theme = theme;
    _accentLight = accentLight;
    _accentDark = accentDark;
    final s = _lastSnapshot;
    if (_hasShownTrack && s != null) {
      _write(s, force: true);
    } else {
      _lastKey ??= '';
      _queue = _queue.then(
        (_) => _save({
          'style': _style,
          'theme': _theme,
          'accent_light': _accentLight,
          'accent_dark': _accentDark,
        }),
      );
    }
  }

  void _onSnapshot(PlayerSnapshot s) {
    _lastSnapshot = s;
    final t = s.current;
    if (t == null && !_hasShownTrack) return;
    if (t != null) {
      _hasShownTrack = true;
      if (t.id != _favId) {
        _favId = t.id;
        _favorite = t.favorite;
        _refreshFavorite();
      }
    }
    _write(s, force: false);
  }

  Future<void> _refreshFavorite() async {
    final lookup = favoriteLookup;
    final id = _favId;
    if (lookup == null || id == null || _disposed) return;
    try {
      final fav = await lookup(id);
      if (_disposed || id != _favId || fav == _favorite) return;
      _favorite = fav;
      final s = _lastSnapshot;
      if (s != null) _write(s, force: false);
    } catch (_) {
      // Keep the queue copy's flag.
    }
  }

  String _key(PlayerSnapshot s, List<Track> up) {
    final t = s.current;
    return [
      t?.id,
      s.playing,
      t?.coverPath,
      s.shuffle,
      s.repeat.index,
      _favorite,
      _style,
      _theme,
      _accentLight,
      _accentDark,
      s.duration.inSeconds,
      for (final u in up) u.id,
    ].join('|');
  }

  void _write(PlayerSnapshot s, {required bool force}) {
    final up = _upNext(s);
    final key = _key(s, up);
    final now = _now();
    final posMs = s.position.inMilliseconds;
    var due = force || key != _lastKey;
    final at = _lastWriteAt;
    if (!due && at != null) {
      final elapsed = now.difference(at);
      if (s.playing && elapsed >= heartbeat) {
        due = true;
      } else if (!s.buffering && elapsed >= seekGap) {
        final expected =
            _lastPosMs + (_lastPlaying ? elapsed.inMilliseconds : 0);
        if ((posMs - expected).abs() > seekTolerance.inMilliseconds) due = true;
      }
    }
    if (!due) return;
    _lastKey = key;
    _lastPosMs = posMs;
    _lastPlaying = s.playing;
    _lastWriteAt = now;
    final data = payload(
      track: s.current,
      snapshot: s,
      upNext: up,
      favorite: _favorite ?? s.current?.favorite ?? false,
      style: _style,
      theme: _theme,
      accentLight: _accentLight,
      accentDark: _accentDark,
      now: now,
    );
    _queue = _queue.then((_) => _save(data));
  }

  List<Track> _upNext(PlayerSnapshot s) {
    if (s.current == null) return const [];
    return [
      for (final i in s.upcoming.take(upNextCount))
        if (i >= 0 && i < s.queue.length) s.queue[i],
    ];
  }

  Future<void> _save(Map<String, Object> data) async {
    if (_disposed) return;
    try {
      await sink.save(data);
    } catch (_) {
      // No widget placed, or the plugin is not ready: not an error for the user.
    }
  }

  /// The exact keys written for the native provider. Pure, so tests can check
  /// them. Positions are milliseconds; [stamp] is the wall-clock time (ms since
  /// epoch) the position was read at, so the native side can add the time that
  /// has passed while playing.
  @visibleForTesting
  static Map<String, Object> payload({
    required Track? track,
    required PlayerSnapshot snapshot,
    required List<Track> upNext,
    required bool favorite,
    required String style,
    required String theme,
    required DateTime now,
    int accentLight = 0,
    int accentDark = 0,
  }) {
    final idle = track == null;
    return {
      'title': track?.title ?? 'TG Music',
      'artist': track?.artist ?? 'Nothing playing',
      'cover': track?.coverPath ?? '',
      'trackId': track?.id ?? '',
      'playing': !idle && snapshot.playing,
      'pos': idle ? 0 : snapshot.position.inMilliseconds,
      'dur': idle ? 0 : snapshot.duration.inMilliseconds,
      'stamp': now.millisecondsSinceEpoch,
      'fav': !idle && favorite,
      'shuffle': !idle && snapshot.shuffle,
      'repeat': idle ? 0 : snapshot.repeat.index, // 0 off, 1 all, 2 one
      'style': style,
      'theme': theme,
      'accent_light': accentLight,
      'accent_dark': accentDark,
      'up_n': upNext.length,
      for (var i = 0; i < upNext.length; i++) ...{
        'up_title_$i': upNext[i].title,
        'up_artist_$i': upNext[i].artist,
        'up_id_$i': upNext[i].id,
      },
    };
  }
}

/// Thin wrapper over [HomeWidget] so tests can record what would be written.
/// Only keys whose value changed since the last call are sent to the platform.
class WidgetData {
  const WidgetData();

  static final Map<String, Object> _written = {};

  /// Writes the keys of [values] the native provider reads (see
  /// [WidgetBridge.payload]), then asks it to redraw.
  Future<void> save(Map<String, Object> values) async {
    for (final e in values.entries) {
      if (_written[e.key] == e.value) continue;
      final v = e.value;
      if (v is String) {
        await HomeWidget.saveWidgetData<String>(e.key, v);
      } else if (v is bool) {
        await HomeWidget.saveWidgetData<bool>(e.key, v);
      } else if (v is int) {
        await HomeWidget.saveWidgetData<int>(e.key, v);
      } else {
        continue;
      }
      _written[e.key] = v;
    }
    await HomeWidget.updateWidget(
      qualifiedAndroidName: WidgetBridge.androidProvider,
    );
  }
}
