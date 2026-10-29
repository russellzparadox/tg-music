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
/// (rampMs 0 jumps at once). `eqIn` / `eqOut` are the two halves of an
/// equal-power crossfade of uncorrelated songs: the value travels from the
/// start to the target as sin(t*pi/2) (`eqIn`) or 1 - cos(t*pi/2) (`eqOut`),
/// so a gain going 0 -> 1 with `eqIn` against a gain going 1 -> 0 with
/// `eqOut` over the same time satisfies out^2 + in^2 = 1 (no mid-fade dip).
enum FxShape { linear, exp, sCurve, step, eqIn, eqOut }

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

/// A generated DJ sound, mixed in natively after the song's effects (so it
/// rings on when the song is cut). The enum names are the wire names.
enum SfxKind {
  /// Noise sweeping up with a rising tone: builds tension into a drop.
  riser,

  /// Reverse cymbal: swells up to a hard stop on the beat.
  swell,

  /// Sub boom, crash and thump on the downbeat.
  impact,

  /// Noise sweeping down while fading: releases energy after a drop.
  downlifter,
}

/// The heard position of one player (content ms of its song) and whether it
/// is playing.
/// [fx] is false when the effects cannot run on the player's stream format
/// (see MixFxProcessor.fxSupported). True when unknown.
typedef MixClock = ({double posMs, bool playing, bool fx});

/// Sends DJ-effect automation to the native processor of a player.
///
/// Times called `atMs` are positions in the content of that player's song;
/// the processor starts the command on the exact sample that has that
/// position, so it lands on the beat whatever the audio latency.
abstract class MixFxApi {
  /// Starts all [steps] at once on the player with the given just_audio id.
  Future<void> automate(String? playerId, List<FxStep> steps);

  /// Starts all [steps] when the player's song reaches [atMs] (at once if it
  /// is already past, with the ramps advanced by the lateness).
  Future<void> automateAt(String? playerId, List<FxStep> steps, double atMs);

  /// Plays a generated [kind] sound from [atMs] for [lengthMs], peak [gain].
  Future<void> sfx(
    String? playerId,
    SfxKind kind,
    double atMs,
    int lengthMs,
    double gain,
  );

  /// Drops the player's scheduled commands and sounds; values stay as they
  /// are.
  Future<void> clearScheduled(String? playerId);

  /// Delays the player's audio by [ms] of silence (positive) or skips [ms] of
  /// it (negative), sample-exact. Used to align two players while silent.
  Future<void> shift(String? playerId, double ms);

  /// Heard positions of [playerIds], read at the same instant. Ids without a
  /// live player (or no native side) are missing from the result.
  Future<Map<String, MixClock>> clock(List<String> playerIds);

  /// Ramps every parameter of the player back to neutral and drops its
  /// scheduled commands and sounds.
  ///
  /// [atNextTrack]: the player is about to load another song (not a mix
  /// hand-off). The native side then jumps to neutral when the old stream is
  /// torn down, so the ramp does not run over the first buffers of the new
  /// song (it would start faded, muffled or with echo).
  Future<void> reset(
    String? playerId, {
    int rampMs = 150,
    bool atNextTrack = false,
  });
}

/// The real thing, over the `com.ryanheise.just_audio.mixfx` channel. A no-op
/// without an id or where the plugin is missing (tests, other platforms).
class MixFx implements MixFxApi {
  MixFx({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.ryanheise.just_audio.mixfx';

  final MethodChannel _channel;

  Future<T?> _call<T>(String method, Map<String, Object> args) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // no native side
    } on PlatformException {
      return null; // cosmetic effect: ignore
    }
  }

  @override
  Future<void> automate(String? playerId, List<FxStep> steps) async {
    if (playerId == null || steps.isEmpty) return;
    if (steps.length == 1) {
      await _call<void>('automate', <String, Object>{
        'id': playerId,
        ...steps.first.toMap(),
      });
    } else {
      await _call<void>('automateMany', <String, Object>{
        'id': playerId,
        'steps': <Map<String, Object>>[for (final s in steps) s.toMap()],
      });
    }
  }

  @override
  Future<void> automateAt(
    String? playerId,
    List<FxStep> steps,
    double atMs,
  ) async {
    if (playerId == null || steps.isEmpty) return;
    await _call<void>('automateMany', <String, Object>{
      'id': playerId,
      'steps': <Map<String, Object>>[
        for (final s in steps) {...s.toMap(), 'atMs': atMs},
      ],
    });
  }

  @override
  Future<void> sfx(
    String? playerId,
    SfxKind kind,
    double atMs,
    int lengthMs,
    double gain,
  ) async {
    if (playerId == null || lengthMs <= 0) return;
    await _call<void>('sfx', <String, Object>{
      'id': playerId,
      'kind': kind.name,
      'atMs': atMs,
      'lengthMs': lengthMs,
      'gain': gain,
    });
  }

  @override
  Future<void> clearScheduled(String? playerId) async {
    if (playerId == null) return;
    await _call<void>('clear', <String, Object>{'id': playerId});
  }

  @override
  Future<void> shift(String? playerId, double ms) async {
    if (playerId == null || ms == 0) return;
    await _call<void>('shift', <String, Object>{'id': playerId, 'ms': ms});
  }

  @override
  Future<Map<String, MixClock>> clock(List<String> playerIds) async {
    if (playerIds.isEmpty) return const {};
    final raw = await _call<Map<Object?, Object?>>('clock', <String, Object>{
      'ids': playerIds,
    });
    final out = <String, MixClock>{};
    raw?.forEach((k, v) {
      if (k is! String || v is! Map) return;
      final pos = v['posMs'];
      if (pos is! num) return;
      out[k] = (
        posMs: pos.toDouble(),
        playing: v['playing'] == true,
        fx: v['fx'] != false,
      );
    });
    return out;
  }

  @override
  Future<void> reset(
    String? playerId, {
    int rampMs = 150,
    bool atNextTrack = false,
  }) async {
    if (playerId == null) return;
    await _call<void>('reset', <String, Object>{
      'id': playerId,
      'rampMs': rampMs,
      if (atNextTrack) 'atNextTrack': true,
    });
  }
}

enum MixFxCallKind { automate, reset, clear, sfx, shift }

/// One call recorded by [RecordingMixFx].
class MixFxCall {
  const MixFxCall.automate(this.playerId, this.steps, {this.atMs})
    : kind = MixFxCallKind.automate,
      atNextTrack = false,
      rampMs = 0,
      sfxKind = null,
      lengthMs = 0,
      value = 0;
  const MixFxCall.reset(this.playerId, this.rampMs, {this.atNextTrack = false})
    : kind = MixFxCallKind.reset,
      steps = const <FxStep>[],
      atMs = null,
      sfxKind = null,
      lengthMs = 0,
      value = 0;
  const MixFxCall.clear(this.playerId)
    : kind = MixFxCallKind.clear,
      atNextTrack = false,
      steps = const <FxStep>[],
      atMs = null,
      rampMs = 0,
      sfxKind = null,
      lengthMs = 0,
      value = 0;
  const MixFxCall.sfx(
    this.playerId,
    SfxKind this.sfxKind,
    double this.atMs,
    this.lengthMs,
    this.value,
  ) : kind = MixFxCallKind.sfx,
      atNextTrack = false,
      steps = const <FxStep>[],
      rampMs = 0;
  const MixFxCall.shift(this.playerId, this.value)
    : kind = MixFxCallKind.shift,
      atNextTrack = false,
      steps = const <FxStep>[],
      atMs = null,
      rampMs = 0,
      sfxKind = null,
      lengthMs = 0;

  final MixFxCallKind kind;
  final String? playerId;
  final List<FxStep> steps;

  /// Content time of a scheduled automation or sound; null = immediate.
  final double? atMs;
  final int rampMs;

  /// A reset sent because the player is about to load another song.
  final bool atNextTrack;
  final SfxKind? sfxKind;
  final int lengthMs;

  /// Sound gain, or shift ms.
  final double value;

  bool get isReset => kind == MixFxCallKind.reset;

  @override
  String toString() => switch (kind) {
    MixFxCallKind.reset => 'reset($playerId, ${rampMs}ms)',
    MixFxCallKind.clear => 'clear($playerId)',
    MixFxCallKind.shift => 'shift($playerId, ${value}ms)',
    MixFxCallKind.sfx =>
      'sfx($playerId, ${sfxKind!.name}@$atMs, ${lengthMs}ms, $value)',
    MixFxCallKind.automate =>
      'automate($playerId${atMs == null ? '' : '@$atMs'}, $steps)',
  };
}

/// Test double: records every call in order and does nothing else.
class RecordingMixFx implements MixFxApi {
  final List<MixFxCall> calls = <MixFxCall>[];

  /// Answers [clock]; none by default (as without a native side).
  Map<String, MixClock> Function(List<String> ids)? clockFn;

  /// Every step ever automated, flattened, optionally for one player.
  List<FxStep> steps([String? playerId]) => <FxStep>[
    for (final c in calls)
      if (c.kind == MixFxCallKind.automate &&
          (playerId == null || c.playerId == playerId))
        ...c.steps,
  ];

  /// Resets recorded, optionally for one player.
  List<MixFxCall> resets([String? playerId]) => <MixFxCall>[
    for (final c in calls)
      if (c.isReset && (playerId == null || c.playerId == playerId)) c,
  ];

  /// Calls of one kind, optionally for one player.
  List<MixFxCall> ofKind(MixFxCallKind kind, [String? playerId]) =>
      <MixFxCall>[
        for (final c in calls)
          if (c.kind == kind && (playerId == null || c.playerId == playerId))
            c,
      ];

  void clear() => calls.clear();

  @override
  Future<void> automate(String? playerId, List<FxStep> steps) async {
    calls.add(MixFxCall.automate(playerId, List<FxStep>.of(steps)));
  }

  @override
  Future<void> automateAt(
    String? playerId,
    List<FxStep> steps,
    double atMs,
  ) async {
    calls.add(MixFxCall.automate(playerId, List<FxStep>.of(steps), atMs: atMs));
  }

  @override
  Future<void> sfx(
    String? playerId,
    SfxKind kind,
    double atMs,
    int lengthMs,
    double gain,
  ) async {
    calls.add(MixFxCall.sfx(playerId, kind, atMs, lengthMs, gain));
  }

  @override
  Future<void> clearScheduled(String? playerId) async {
    calls.add(MixFxCall.clear(playerId));
  }

  @override
  Future<void> shift(String? playerId, double ms) async {
    calls.add(MixFxCall.shift(playerId, ms));
  }

  @override
  Future<Map<String, MixClock>> clock(List<String> playerIds) async =>
      clockFn?.call(playerIds) ?? const {};

  @override
  Future<void> reset(
    String? playerId, {
    int rampMs = 150,
    bool atNextTrack = false,
  }) async {
    calls.add(MixFxCall.reset(playerId, rampMs, atNextTrack: atNextTrack));
  }
}
