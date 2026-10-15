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
final analysisServiceProvider = Provider<AnalysisService>(
  (ref) => AnalysisService(
    analyzer: ref.watch(trackAnalyzerApiProvider),
    dao: ref.watch(trackAnalysisDaoProvider),
  ),
);
