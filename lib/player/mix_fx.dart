import 'package:flutter/services.dart';

/// DJ effect parameters of the native MixFxProcessor (vendored just_audio).
/// The enum names are the wire names.
enum FxParam {
  /// Linear gain, 0..1 (neutral 1).
  gain,

  /// High-pass cutoff, 20..2000 Hz (neutral 20 = bypass).
  lowCutHz,

  /// Low-pass cutoff, 500..20000 Hz (neutral 20000 = bypass).
  highCutHz,

  /// Low shelf at 150 Hz, -40..+3 dB (neutral 0).
  bassDb,

  /// Echo mix, 0..0.6 (neutral 0).
  echoWet,

  /// Echo delay length in ms (max 2000, applied at once, never ramped).
  echoMs,
}

/// How a parameter travels from its current value to the target.
/// `step` holds the current value for `rampMs`, then jumps to the target
/// (rampMs 0 jumps at once).
enum FxShape { linear, exp, sCurve, step }

/// One ramp: move [param] to [target] over [rampMs] using [shape].
class FxStep {
  const FxStep(
    this.param,
    this.target, {
    this.rampMs = 0,
    this.shape = FxShape.linear,
  });

  final FxParam param;
  final double target;
  final int rampMs;
  final FxShape shape;

  Map<String, Object> toMap() => <String, Object>{
    'param': param.name,
    'target': target,
    'rampMs': rampMs,
    'shape': shape.name,
  };

  @override
  bool operator ==(Object other) =>
      other is FxStep &&
      other.param == param &&
      other.target == target &&
      other.rampMs == rampMs &&
      other.shape == shape;

  @override
  int get hashCode => Object.hash(param, target, rampMs, shape);

  @override
  String toString() =>
      'FxStep(${param.name}->$target, ${rampMs}ms, '
      '${shape.name})';
}

/// Sends DJ-effect automation to the native processor of a player.
abstract class MixFxApi {
  /// Starts all [steps] at once on the player with the given just_audio id.
  Future<void> automate(String? playerId, List<FxStep> steps);

  /// Ramps every parameter of the player back to neutral.
  Future<void> reset(String? playerId, {int rampMs = 150});
}

/// The real thing, over the `com.ryanheise.just_audio.mixfx` channel. A no-op
/// without an id or where the plugin is missing (tests, other platforms).
class MixFx implements MixFxApi {
  MixFx({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.ryanheise.just_audio.mixfx';

  final MethodChannel _channel;

  @override
  Future<void> automate(String? playerId, List<FxStep> steps) async {
    if (playerId == null || steps.isEmpty) return;
    try {
      if (steps.length == 1) {
        await _channel.invokeMethod<void>('automate', <String, Object>{
          'id': playerId,
          ...steps.first.toMap(),
        });
      } else {
        await _channel.invokeMethod<void>('automateMany', <String, Object>{
          'id': playerId,
          'steps': <Map<String, Object>>[for (final s in steps) s.toMap()],
        });
      }
    } on MissingPluginException {
      // No native side: nothing to automate.
    } on PlatformException {
      // Cosmetic effect: ignore.
    }
  }

  @override
  Future<void> reset(String? playerId, {int rampMs = 150}) async {
    if (playerId == null) return;
    try {
      await _channel.invokeMethod<void>('reset', <String, Object>{
        'id': playerId,
        'rampMs': rampMs,
      });
    } on MissingPluginException {
      // No native side.
    } on PlatformException {
      // Cosmetic effect: ignore.
    }
  }
}

/// One call recorded by [RecordingMixFx].
class MixFxCall {
  const MixFxCall.automate(this.playerId, this.steps)
    : isReset = false,
      rampMs = 0;
  const MixFxCall.reset(this.playerId, this.rampMs)
    : isReset = true,
      steps = const <FxStep>[];

  final String? playerId;
  final bool isReset;
  final List<FxStep> steps;
  final int rampMs;

  @override
  String toString() =>
      isReset ? 'reset($playerId, ${rampMs}ms)' : 'automate($playerId, $steps)';
}

/// Test double: records every call in order and does nothing else.
class RecordingMixFx implements MixFxApi {
  final List<MixFxCall> calls = <MixFxCall>[];

  /// Every step ever automated, flattened, optionally for one player.
  List<FxStep> steps([String? playerId]) => <FxStep>[
    for (final c in calls)
      if (!c.isReset && (playerId == null || c.playerId == playerId))
        ...c.steps,
  ];

  /// Resets recorded, optionally for one player.
  List<MixFxCall> resets([String? playerId]) => <MixFxCall>[
    for (final c in calls)
      if (c.isReset && (playerId == null || c.playerId == playerId)) c,
  ];

  void clear() => calls.clear();

  @override
  Future<void> automate(String? playerId, List<FxStep> steps) async {
    calls.add(MixFxCall.automate(playerId, List<FxStep>.of(steps)));
  }

  @override
  Future<void> reset(String? playerId, {int rampMs = 150}) async {
    calls.add(MixFxCall.reset(playerId, rampMs));
  }
}

/// Alias used by tests elsewhere.
typedef FakeMixFx = RecordingMixFx;
