import 'package:flutter/services.dart';

import '../core/diagnostics.dart';
import 'track_analysis.dart';

/// Native side of the analysis. Injectable so tests never touch a channel.
abstract class TrackAnalyzerApi {
  /// Analyzes the audio file at [path]. Null means "no analysis" (any failure).
  Future<TrackAnalysis?> analyze(String path);
}

/// Talks to `TrackAnalyzer.kt` over `com.amirhosin.tg_music/analysis`.
///
/// Call `analyze({path: String})`; the reply is a map with keys bpm,
/// bpmConfidence, beatMs, firstBeatMs, startMs, endMs, introEndMs,
/// outroStartMs, loudnessDb, durationMs, keyIndex, keyConfidence (numbers) and
/// phrases (list of {startMs, energy}). Errors reply with a
/// PlatformException, which becomes null here.
class ChannelTrackAnalyzer implements TrackAnalyzerApi {
  ChannelTrackAnalyzer([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'com.amirhosin.tg_music/analysis';
  final MethodChannel _channel;

  @override
  Future<TrackAnalysis?> analyze(String path) async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'analyze',
        {'path': path},
      );
      if (raw == null) return null;
      return TrackAnalysis.fromJson(raw, version: TrackAnalysis.currentVersion);
    } catch (e) {
      Diagnostics.log('analysis', 'failed for $path: $e');
      return null;
    }
  }
}
