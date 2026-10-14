import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/lyrics_dao.dart';
import '../lyrics/lyrics_service.dart';
import 'providers.dart';

final lyricsDaoProvider = Provider<LyricsDao>(
  (ref) => LyricsDao(ref.watch(repositoryProvider)),
);

final lyricsServiceProvider = Provider<LyricsService>(
  (ref) => LyricsService(ref.watch(lyricsDaoProvider)),
);

/// Keyed by track id, not Track: a Track has no value equality, so a Track key
/// would refetch whenever a new object for the same track appears. The track
/// is read from the repository inside the provider.
final lyricsProvider = FutureProvider.family<Lyrics?, String>((
  ref,
  trackId,
) async {
  final repo = ref.watch(repositoryProvider);
  final service = ref.watch(lyricsServiceProvider);
  final track = await repo.trackById(trackId);
  if (track == null) return null;
  return service.lyricsFor(track);
});
