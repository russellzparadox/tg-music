import 'dart:math';

import '../core/audio_path.dart';
import '../core/models/track.dart';
import 'automix.dart';

/// Songs AutoMix may choose from, each with its analysis. The source decides
/// what the library offers (queue remainder plus library, no hidden songs).
typedef MixCandidateSource = Future<List<(Track, MixAnalysis)>> Function();

/// Chooses the song that mixes best after the current one ("Let AutoMix
/// choose").
class NextTrackPicker {
  NextTrackPicker({
    MixCandidateSource? source,
    Random? rng,
    DateTime Function()? clock,
    MixStyle Function()? style,
  }) : source = source ?? (() async => const []),
       _rng = rng ?? Random(),
       _clock = clock ?? DateTime.now,
       _style = style ?? (() => MixStyle.dj);

  final MixCandidateSource source;
  final Random _rng;
  final DateTime Function() _clock;

  /// Read at every pick, so the user's AutoMix style applies as it is set.
  final MixStyle Function() _style;

  /// With fewer qualifying songs than this, the queue is followed.
  static const int minCandidates = 3;
  static const Duration recentWindow = Duration(hours: 2);
  static const double sameArtistBonus = 0.4;
  static const double sameGenreBonus = 0.2;
  static const double sameCap = 0.5;
  static const double favoriteBonus = 0.3;
  static const double jitter = 0.3;

  /// The best next song after [current], or null to follow the queue.
  /// [exclude] holds ids that must not be picked (the current song...).
  Future<Track?> pick({
    required Track current,
    required MixAnalysis currentAnalysis,
    Set<String> exclude = const {},
  }) async {
    final all = await source();
    final now = _clock();
    final pool = <(Track, MixAnalysis)>[];
    final seen = <String>{};
    for (final c in all) {
      final t = c.$1;
      if (t.id == current.id || exclude.contains(t.id) || !seen.add(t.id)) {
        continue;
      }
      if (!isUsableAudioFile(t.localPath, t.expectedLocalSize)) continue;
      final last = t.lastPlayed;
      if (last != null && now.difference(last) < recentWindow) continue;
      pool.add(c);
    }
    if (pool.length < minCandidates) return null;
    final style = _style();
    Track? best;
    var bestScore = double.negativeInfinity;
    for (final c in pool) {
      final base = transitionScore(currentAnalysis, c.$2, style: style);
      if (base == null) continue;
      var same = 0.0;
      if (c.$1.artist == current.artist &&
          current.artist != Track.unknownArtist) {
        same += sameArtistBonus;
      }
      if (c.$1.genre == current.genre && current.genre != Track.unknownGenre) {
        same += sameGenreBonus;
      }
      final score =
          base +
          min(same, sameCap) +
          (c.$1.favorite ? favoriteBonus : 0) +
          _rng.nextDouble() * jitter;
      if (score > bestScore) {
        bestScore = score;
        best = c.$1;
      }
    }
    return best;
  }
}
