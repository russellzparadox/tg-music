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

/// Track id plus whether to bypass the cache. A record, so Riverpod compares
/// it by value; a Track has no value equality and would refetch on every new
/// object for the same track.
typedef LyricsRequest = ({String trackId, bool forceRefresh});

/// The track is read from the repository by id. Throws
/// [LyricsUnavailableException] when offline with nothing cached.
///
/// Not retried: Riverpod would otherwise re-run a failed lookup up to ten
/// times in the background, hitting LRCLIB behind the error panel. The Retry
/// button invalidates the provider instead.
final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, LyricsRequest>(
  (ref, request) async {
    final repo = ref.watch(repositoryProvider);
    final service = ref.watch(lyricsServiceProvider);
    final track = await repo.trackById(request.trackId);
    if (track == null) return null;
    return service.lyricsFor(track, forceRefresh: request.forceRefresh);
  },
  retry: (_, _) => null,
);
