/// YouTube Music client layer: InnerTube API, parsers, models and stream
/// resolution. Nothing here touches the UI, the player or the database.
///
/// Typical use:
///   final api = YtMusicApi();
///   final results = await api.search('query', filter: YtSearchFilter.songs);
///   final stream = await YtStreamResolver(player: api).resolve(videoId);
library;

export 'explode_fallback.dart';
export 'innertube/innertube_client.dart';
export 'innertube/music_api.dart';
export 'models.dart';
export 'stream_resolver.dart';
