import 'dart:convert';

/// Result of the on-device signal analysis of one local song (AutoMix).
///
/// All times are milliseconds from the start of the file. [beatMs] is the beat
/// period; beat k sits at `firstBeatMs + k * beatMs`. [downbeatMs] is the first
/// bar line (`firstBeatMs + k * beatMs`, k in 0..3); null when it was not
/// measured (analyses made before version 3).
/// One phrase boundary: where it starts and how loud it is (0..1, relative to
/// the song's loud median).
class AnalysisPhrase {
  const AnalysisPhrase(this.startMs, this.energy);
  final int startMs;
  final double energy;

  Map<String, Object?> toJson() => {'startMs': startMs, 'energy': energy};
}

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
    this.downbeatMs,
    this.phrases = const [],
    this.keyIndex = -1,
    this.keyConfidence = 0,
  });

  /// Bump when the analysis algorithm changes; older stored rows re-analyze.
  /// 3: downbeat (bar line) detection, phrases anchored on it, frame-centre
  /// beat phase, low-passed decimation.
  static const int currentVersion = 3;

  final int version;
  final double bpm;

  /// 0..1 peak sharpness of the tempo estimate.
  final double bpmConfidence;
  final double beatMs;
  final double firstBeatMs;

  /// First bar line; see the class comment. Null when not measured.
  final double? downbeatMs;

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

  /// Phrase boundaries (8 bars on the beat grid, or 16 s chunks).
  final List<AnalysisPhrase> phrases;

  /// 0-11 major C..B, 12-23 minor C..B; -1 when unknown.
  final int keyIndex;
  final double keyConfidence;

  static const _camelotMajor = [
    '8B',
    '3B',
    '10B',
    '5B',
    '12B',
    '7B',
    '2B',
    '9B',
    '4B',
    '11B',
    '6B',
    '1B', //
  ];
  static const _camelotMinor = [
    '5A',
    '12A',
    '7A',
    '2A',
    '9A',
    '4A',
    '11A',
    '6A',
    '1A',
    '8A',
    '3A',
    '10A', //
  ];

  /// Camelot wheel code of the key (for example "8A"); null when unknown.
  String? get camelot {
    if (keyIndex < 0 || keyIndex > 23) return null;
    return keyIndex < 12
        ? _camelotMajor[keyIndex]
        : _camelotMinor[keyIndex - 12];
  }

  bool get isCurrent => version >= currentVersion;

  Map<String, Object?> toJson() => {
    'version': version,
    'bpm': bpm,
    'bpmConfidence': bpmConfidence,
    'beatMs': beatMs,
    'firstBeatMs': firstBeatMs,
    'downbeatMs': downbeatMs,
    'startMs': startMs,
    'endMs': endMs,
    'introEndMs': introEndMs,
    'outroStartMs': outroStartMs,
    'loudnessDb': loudnessDb,
    'durationMs': durationMs,
    'phrases': [for (final p in phrases) p.toJson()],
    'keyIndex': keyIndex,
    'keyConfidence': keyConfidence,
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
        // Absent in JSON cached before version 3; stays null then.
        downbeatMs: json['downbeatMs'] is num
            ? (json['downbeatMs'] as num).toDouble()
            : null,
        startMs: n('startMs').round(),
        endMs: n('endMs').round(),
        introEndMs: n('introEndMs').round(),
        outroStartMs: n('outroStartMs').round(),
        loudnessDb: loud,
        durationMs: n('durationMs').round(),
        phrases: [
          for (final p in (json['phrases'] as List? ?? const []))
            AnalysisPhrase(
              ((p as Map)['startMs'] as num).round(),
              (p['energy'] as num).toDouble(),
            ),
        ],
        keyIndex: (json['keyIndex'] as num?)?.round() ?? -1,
        keyConfidence: (json['keyConfidence'] as num?)?.toDouble() ?? 0,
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
