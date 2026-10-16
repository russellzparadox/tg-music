import '../../core/models/track.dart';
import '../lrclib_client.dart';
import '../lyrics_provider.dart';

/// LRCLIB (https://lrclib.net) behind the [LyricsProvider] interface. The
/// lookup and matching live in [LrclibClient].
class LrclibProvider extends LyricsProvider {
  LrclibProvider([LrclibClient? client]) : client = client ?? LrclibClient();

  final LrclibClient client;

  @override
  String get id => 'lrclib';

  @override
  String get displayName => 'LRCLIB';

  @override
  bool get returnsSynced => true;

  @override
  Future<LyricsResult?> fetch(
    Track track, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      final r = await client.fetch(track);
      if (r == null) return null;
      return LyricsResult(
        synced: r.syncedLrc,
        plain: r.plainLyrics,
        instrumental: r.instrumental,
      );
    } on LrclibUnavailableException catch (e) {
      throw ProviderUnavailableException(e.cause);
    }
  }
}
