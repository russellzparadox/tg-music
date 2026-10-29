import '../audio/analysis_service.dart';
import '../audio/track_analysis.dart';
import '../core/models/track.dart';
import 'automix.dart';

/// The planner's view of a stored analysis.
MixAnalysis mixAnalysisOf(TrackAnalysis a) => MixAnalysis(
      bpm: a.bpm,
      bpmConfidence: a.bpmConfidence,
      beatMs: a.beatMs,
      firstBeatMs: a.firstBeatMs,
      downbeatMs: a.downbeatMs,
      startMs: a.startMs,
      endMs: a.endMs,
      introEndMs: a.introEndMs,
      outroStartMs: a.outroStartMs,
      loudnessDb: a.loudnessDb,
      durationMs: a.durationMs,
      phrases: [
        for (final p in a.phrases) (startMs: p.startMs, energy: p.energy),
      ],
      keyIndex: a.keyIndex,
      keyConfidence: a.keyConfidence,
    );

/// Analysis lookup for the player, backed by [service].
MixAnalysisLookup mixLookupFor(AnalysisService service) => (Track t) async {
      final a = await service.analysisFor(t);
      return a == null ? null : mixAnalysisOf(a);
    };

/// AutoMix candidates: analysed local songs. [AnalysisService.analyzedLibrary]
/// resolves ids through tracksByIds, which already leaves hidden songs out.
Future<List<(Track, MixAnalysis)>> mixCandidatesFrom(
  AnalysisService service,
) async => [
      for (final (t, a) in await service.analyzedLibrary())
        (t, mixAnalysisOf(a)),
    ];
