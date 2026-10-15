import 'dart:convert';

/// Result of the on-device signal analysis of one local song (AutoMix).
///
/// All times are milliseconds from the start of the file. [beatMs] is the beat
/// period; beat k sits at `firstBeatMs + k * beatMs`.
class TrackAnalysis {
  const TrackAnalysis({
    this.version = currentVersion,
    required this.bpm,
    required this.bpmConfidence,
    required this.beatMs,
    required this.firstBeatMs,
    required this.startMs,
    required this.endMs,
    required this.introEndMs,
    required this.outroStartMs,
    required this.loudnessDb,
    required this.durationMs,
  });

  /// Bump when the analysis algorithm changes; older stored rows re-analyze.
  static const int currentVersion = 1;

  final int version;
  final double bpm;

  /// 0..1 peak sharpness of the tempo estimate.
  final double bpmConfidence;
  final double beatMs;
  final double firstBeatMs;

  /// First / last audible moment (silence trimmed).
  final int startMs;
  final int endMs;

  /// Where the song first reaches its full energy.
  final int introEndMs;

  /// After this point the energy stays low until [endMs].
  final int outroStartMs;

  /// RMS level in dBFS of the loud part.
  final double loudnessDb;
  final int durationMs;

  bool get isCurrent => version >= currentVersion;

  Map<String, Object?> toJson() => {
    'version': version,
    'bpm': bpm,
    'bpmConfidence': bpmConfidence,
    'beatMs': beatMs,
    'firstBeatMs': firstBeatMs,
    'startMs': startMs,
    'endMs': endMs,
    'introEndMs': introEndMs,
    'outroStartMs': outroStartMs,
    'loudnessDb': loudnessDb,
    'durationMs': durationMs,
  };

  String encode() => jsonEncode(toJson());

  /// Parses [json]; returns null when a field is missing or has a wrong type.
  static TrackAnalysis? fromJson(Map<dynamic, dynamic> json, {int? version}) {
    try {
      num n(String k) => json[k] as num;
      final bpm = n('bpm').toDouble();
      final loud = n('loudnessDb').toDouble();
      if (!bpm.isFinite || !loud.isFinite) return null;
      return TrackAnalysis(
        version:
            version ?? (json['version'] as num?)?.toInt() ?? currentVersion,
        bpm: bpm,
        bpmConfidence: n('bpmConfidence').toDouble(),
        beatMs: n('beatMs').toDouble(),
        firstBeatMs: n('firstBeatMs').toDouble(),
        startMs: n('startMs').round(),
        endMs: n('endMs').round(),
        introEndMs: n('introEndMs').round(),
        outroStartMs: n('outroStartMs').round(),
        loudnessDb: loud,
        durationMs: n('durationMs').round(),
      );
    } catch (_) {
      return null;
    }
  }

  static TrackAnalysis? decode(String source) {
    try {
      final v = jsonDecode(source);
      return v is Map ? fromJson(v) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is TrackAnalysis && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;

  @override
  String toString() => 'TrackAnalysis(${encode()})';
}
