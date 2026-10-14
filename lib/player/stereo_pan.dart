import 'dart:async';

import 'package:flutter/animation.dart';
import 'package:flutter/services.dart';

/// Throttled sender of the native stereo balance (the vendored just_audio's
/// `StereoBalanceProcessor`) for ONE player, over
/// `com.ryanheise.just_audio.balance`.
///
/// Balance runs from -1 (left only) to 1 (right only). Calls are throttled to
/// roughly 60 Hz with a trailing send, so the last value always gets through.
/// Each call carries the just_audio player id from [idProvider] (null means
/// "every player" on the native side). The channel is a no-op where the plugin
/// is missing (tests, other platforms).
class PanChannel {
  PanChannel({this.idProvider});

  /// Minimum gap between two native calls (~60 Hz).
  static const Duration sendInterval = Duration(milliseconds: 16);

  /// The just_audio player id this channel pans; read at every send because
  /// the id only exists once the player has been initialised natively.
  String? Function()? idProvider;

  MethodChannel channel = const MethodChannel(StereoPan.channelName);
  bool enabled = true;
  double _value = 0; // latest requested balance
  double _sent = 0; // last balance handed to the platform
  String? _sentId; // player id that [_sent] was sent for
  bool _hasPending = false;
  Timer? _cooldown;
  Timer? _animation;
  Completer<void>? _animationDone;

  /// Replaces the platform call with a fake (tests): receives each balance
  /// that would be sent over the channel.
  Future<void> Function(double balance)? debugSender;

  /// Restores the initial state (tests).
  void reset() {
    _cancelAnimation();
    _cooldown?.cancel();
    _cooldown = null;
    _hasPending = false;
    _value = 0;
    _sent = 0;
    _sentId = null;
    enabled = true;
    channel = const MethodChannel(StereoPan.channelName);
    debugSender = null;
  }

  /// Latest requested balance.
  double get value => _value;

  /// Turning it off recenters the audio.
  void setEnabled(bool on) {
    if (enabled == on) return;
    enabled = on;
    if (!on) {
      _cancelAnimation();
      _value = 0;
      _flushNow();
    }
  }

  /// Sets the balance (clamped to -1..1), cancelling a running animation.
  void setBalance(double balance) {
    if (!enabled) return;
    _cancelAnimation();
    _set(balance);
  }

  /// A tiny offset snaps to centre so the audio ends up exactly centred.
  void onDragProgress(double dx) {
    if (dx.abs() < 0.01) {
      // Recentering must always reach the platform, even inside the send
      // cooldown, so the audio never stays panned after a swipe ends.
      recenter();
      return;
    }
    setBalance(dx);
  }

  /// Centres the balance now, cancelling any animation. Never throttled.
  void recenter() {
    if (!enabled) return;
    _cancelAnimation();
    _value = 0;
    _flushNow();
  }

  /// Animates from the current balance to [target] over [duration] with an
  /// ease-out curve. A later [setBalance] or [animateTo] cancels it. The
  /// returned future completes when the animation ends or is cancelled.
  Future<void> animateTo(
    double target,
    Duration duration, {
    Curve curve = Curves.easeOutCubic,
  }) {
    if (!enabled) return Future<void>.value();
    _cancelAnimation();
    final end = target.clamp(-1.0, 1.0).toDouble();
    if (duration <= Duration.zero) {
      _set(end);
      return Future<void>.value();
    }
    final start = _value;
    final done = Completer<void>();
    var elapsed = Duration.zero;
    _animation = Timer.periodic(sendInterval, (timer) {
      elapsed += sendInterval;
      if (elapsed >= duration) {
        timer.cancel();
        _animation = null;
        _set(end);
        if (!done.isCompleted) done.complete();
        return;
      }
      final t = curve.transform(elapsed.inMicroseconds / duration.inMicroseconds);
      _set(start + (end - start) * t);
    });
    _animationDone = done;
    return done.future;
  }

  /// Cancels timers (player released).
  void dispose() {
    _cancelAnimation();
    _cooldown?.cancel();
    _cooldown = null;
    _hasPending = false;
  }

  void _cancelAnimation() {
    _animation?.cancel();
    _animation = null;
    final done = _animationDone;
    _animationDone = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  void _set(double balance) {
    _value = balance.clamp(-1.0, 1.0).toDouble();
    if (_cooldown == null) {
      _send();
      _cooldown = Timer(sendInterval, _onCooldown);
    } else {
      _hasPending = true;
    }
  }

  void _onCooldown() {
    _cooldown = null;
    if (_hasPending) {
      _hasPending = false;
      _send();
      _cooldown = Timer(sendInterval, _onCooldown);
    }
  }

  void _flushNow() {
    _cooldown?.cancel();
    _cooldown = null;
    _hasPending = false;
    _send();
  }

  String? _currentId() {
    try {
      return idProvider?.call();
    } catch (_) {
      return null; // e.g. a fake player in tests
    }
  }

  void _send() {
    final id = _currentId();
    if (_value == _sent && id == _sentId) return;
    _sent = _value;
    _sentId = id;
    unawaited(_invoke(id, _value));
  }

  Future<void> _invoke(String? id, double balance) async {
    try {
      final fake = debugSender;
      if (fake != null) return await fake(balance);
      await channel.invokeMethod<void>('setBalance', <String, Object>{
        'id': ?id,
        'value': balance,
      });
    } on MissingPluginException {
      // No native side (tests, desktop): nothing to do.
    } on PlatformException {
      // Ignore: the effect is cosmetic.
    }
  }
}

/// The app-wide stereo swipe effect for the MAIN player: a static facade over
/// one [PanChannel]. The swipe preview's second player has its own channel.
class StereoPan {
  StereoPan._();

  static const String channelName = 'com.ryanheise.just_audio.balance';

  /// Minimum gap between two native calls (~60 Hz).
  static const Duration sendInterval = PanChannel.sendInterval;

  /// The channel of the main player.
  static final PanChannel main = PanChannel();

  /// Where the main player's just_audio id comes from (set by PlayerService).
  static set mainIdProvider(String? Function()? provider) =>
      main.idProvider = provider;

  /// Replaces the channel (tests).
  static void debugSetChannel(MethodChannel channel) => main.channel = channel;

  /// Replaces the platform call with a fake (tests): receives each balance
  /// that would be sent over the channel.
  static void debugSetSender(Future<void> Function(double balance)? sender) =>
      main.debugSender = sender;

  /// Restores the initial state (tests).
  static void debugReset() {
    main.reset();
    main.idProvider = null;
  }

  /// Whether the effect is on. Turning it off recenters the audio.
  static bool get enabled => main.enabled;
  static set enabled(bool on) => main.setEnabled(on);

  /// Latest requested balance.
  static double get value => main.value;

  /// Sets the balance (clamped to -1..1), cancelling a running animation.
  static void setBalance(double balance) => main.setBalance(balance);

  /// Hook for `TrackSwipe.onDragProgress`: the swipe offset (-1..1 of the
  /// width) is the balance, so dragging left pans left. The offset keeps
  /// reporting through the slide-out, the new track entering and the
  /// spring-back, so those pan along without extra calls.
  static void onDragProgress(double dx) => main.onDragProgress(dx);

  /// Centres the balance now, cancelling any animation. Never throttled.
  static void recenter() => main.recenter();

  /// See [PanChannel.animateTo].
  static Future<void> animateTo(
    double target,
    Duration duration, {
    Curve curve = Curves.easeOutCubic,
  }) => main.animateTo(target, duration, curve: curve);
}
