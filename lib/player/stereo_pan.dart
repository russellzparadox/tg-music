import 'dart:async';

import 'package:flutter/animation.dart';
import 'package:flutter/services.dart';

/// Drives the native stereo balance (the vendored just_audio's
/// `StereoBalanceProcessor`) over `com.ryanheise.just_audio.balance`.
///
/// Balance runs from -1 (left only) to 1 (right only). Calls are throttled to
/// roughly 60 Hz with a trailing send, so the last value always gets through.
/// The channel is a no-op where the plugin is missing (tests, other
/// platforms).
class StereoPan {
  StereoPan._();

  static const String channelName = 'com.ryanheise.just_audio.balance';

  /// Minimum gap between two native calls (~60 Hz).
  static const Duration sendInterval = Duration(milliseconds: 16);

  static MethodChannel _channel = const MethodChannel(channelName);
  static bool _enabled = true;
  static double _value = 0; // latest requested balance
  static double _sent = 0; // last balance handed to the platform
  static bool _hasPending = false;
  static Timer? _cooldown;
  static Timer? _animation;

  /// Replaces the channel (tests).
  static void debugSetChannel(MethodChannel channel) => _channel = channel;

  /// Replaces the platform call with a fake (tests): receives each balance
  /// that would be sent over the channel.
  static Future<void> Function(double balance)? _debugSender;
  static void debugSetSender(Future<void> Function(double balance)? sender) =>
      _debugSender = sender;

  /// Restores the initial state (tests).
  static void debugReset() {
    _cancelAnimation();
    _cooldown?.cancel();
    _cooldown = null;
    _hasPending = false;
    _value = 0;
    _sent = 0;
    _enabled = true;
    _channel = const MethodChannel(channelName);
    _debugSender = null;
  }

  /// Whether the effect is on. Turning it off recenters the audio.
  static bool get enabled => _enabled;
  static set enabled(bool on) {
    if (_enabled == on) return;
    _enabled = on;
    if (!on) {
      _cancelAnimation();
      _value = 0;
      _flushNow();
    }
  }

  /// Latest requested balance.
  static double get value => _value;

  /// Sets the balance (clamped to -1..1), cancelling a running animation.
  static void setBalance(double balance) {
    if (!_enabled) return;
    _cancelAnimation();
    _set(balance);
  }

  /// Hook for `TrackSwipe.onDragProgress`: the swipe offset (-1..1 of the
  /// width) is the balance, so dragging left pans left. The offset keeps
  /// reporting through the slide-out, the new track entering from the other
  /// side and the spring-back, so those pan along without extra calls. A tiny
  /// offset snaps to centre so the audio ends up exactly centred.
  static void onDragProgress(double dx) {
    if (dx.abs() < 0.01) {
      // Recentering must always reach the platform, even inside the send
      // cooldown, so the audio never stays panned after a swipe ends.
      recenter();
      return;
    }
    setBalance(dx);
  }

  /// Centres the balance now, cancelling any animation. Never throttled.
  static void recenter() {
    if (!_enabled) return;
    _cancelAnimation();
    _value = 0;
    _flushNow();
  }

  /// Animates from the current balance to [target] over [duration] with an
  /// ease-out curve. A later [setBalance] or [animateTo] cancels it. The
  /// returned future completes when the animation ends or is cancelled.
  static Future<void> animateTo(
    double target,
    Duration duration, {
    Curve curve = Curves.easeOutCubic,
  }) {
    if (!_enabled) return Future<void>.value();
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

  static Completer<void>? _animationDone;

  static void _cancelAnimation() {
    _animation?.cancel();
    _animation = null;
    final done = _animationDone;
    _animationDone = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  static void _set(double balance) {
    _value = balance.clamp(-1.0, 1.0).toDouble();
    if (_cooldown == null) {
      _send();
      _cooldown = Timer(sendInterval, _onCooldown);
    } else {
      _hasPending = true;
    }
  }

  static void _onCooldown() {
    _cooldown = null;
    if (_hasPending) {
      _hasPending = false;
      _send();
      _cooldown = Timer(sendInterval, _onCooldown);
    }
  }

  static void _flushNow() {
    _cooldown?.cancel();
    _cooldown = null;
    _hasPending = false;
    _send();
  }

  static void _send() {
    if (_value == _sent) return;
    _sent = _value;
    unawaited(_invoke(_value));
  }

  static Future<void> _invoke(double balance) async {
    try {
      final fake = _debugSender;
      if (fake != null) return await fake(balance);
      await _channel.invokeMethod<void>('setBalance', balance);
    } on MissingPluginException {
      // No native side (tests, desktop): nothing to do.
    } on PlatformException {
      // Ignore: the effect is cosmetic.
    }
  }
}
