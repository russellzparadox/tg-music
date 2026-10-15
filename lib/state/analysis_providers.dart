import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../audio/analysis_channel.dart';
import '../audio/analysis_service.dart';
import '../data/track_analysis_dao.dart';
import 'providers.dart';

final trackAnalyzerApiProvider = Provider<TrackAnalyzerApi>(
  (ref) => ChannelTrackAnalyzer(),
);

final trackAnalysisDaoProvider = Provider<TrackAnalysisDao>(
  (ref) => TrackAnalysisDao(ref.watch(repositoryProvider)),
);

/// Lazy single-flight analysis of local songs for AutoMix. Override
/// [trackAnalyzerApiProvider] in tests.
///
/// Call `startBackground()` once (the player does, or app start) to grow the
/// pool of analysed songs while idle.
final analysisServiceProvider = Provider<AnalysisService>((ref) {
  final repo = ref.watch(repositoryProvider);
  final service = AnalysisService(
    analyzer: ref.watch(trackAnalyzerApiProvider),
    dao: ref.watch(trackAnalysisDaoProvider),
    tracksByIds: repo.tracksByIds,
    downloadedTracks: repo.downloadedTracks,
  );
  ref.onDispose(service.dispose);
  return service;
});
