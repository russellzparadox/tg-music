import '../core/diagnostics.dart';
import 'innertube/innertube_client.dart';
import 'models.dart';

/// Where [YtStreamResolver] gets player answers. [YtMusicApi] implements it;
/// tests use a fake.
abstract interface class YtPlayerSource {
  Future<YtPlayerResult> player(String videoId);
}

/// Deciphers a song's audio streams itself. Used only when InnerTube gives
/// ciphered URLs for every client. Return null when no audio stream is found.
abstract interface class YtDecipherFallback {
  Future<YtResolvedStream?> audioStream(String videoId);
}

/// Which path produced a stream, for logs and tests.
enum YtStreamOrigin { androidVr, ios, deciphered }

/// One way of finding a stream. See [ytStreamOrder].
enum YtStreamPath {
  /// [YtDecipherFallback] (youtube_explode_dart): maintained and handles the
  /// ciphers, so it is tried first.
  explode,

  /// The InnerTube player clients (ANDROID_VR, then IOS) in [YtPlayerSource].
  innertube,
}

/// The order [YtStreamResolver] tries the stream paths in. A constant, so the
/// order is changed in one place. Every attempt is logged to Diagnostics
/// under the 'yt' tag, with the path that succeeded or failed.
const List<YtStreamPath> ytStreamOrder = [
  YtStreamPath.explode,
  YtStreamPath.innertube,
];

/// A playable audio URL with its expiry.
class YtResolvedStream {
  const YtResolvedStream({
    required this.videoId,
    required this.url,
    required this.origin,
    required this.expiresAt,
    this.mimeType,
    this.itag,
    this.bitrate,
    this.contentLength,
    this.approxDurationMs,
  });

  final String videoId;
  final String url;
  final YtStreamOrigin origin;

  /// When the URL stops working (UTC).
  final DateTime expiresAt;
  final String? mimeType;
  final int? itag;

  /// Bits per second.
  final int? bitrate;
  final int? contentLength;
  final int? approxDurationMs;

  @override
  String toString() => 'YtResolvedStream($videoId, ${origin.name}, $expiresAt)';
}

/// Turns a video id into a playable audio URL, caching it in memory until
/// shortly before it expires.
///
/// Tries the paths of [ytStreamOrder] in turn and keeps the first stream found.
/// A path that throws or finds nothing is logged and the next one runs. When
/// every path fails, the error is a [YtException] with friendly text: the
/// unavailable reason if InnerTube said the song cannot be played, otherwise
/// the last network error, otherwise a generic message. Concurrent calls for
/// one video share a single attempt.
///
/// When playback gets a 403, call [invalidate] and resolve again.
class YtStreamResolver {
  YtStreamResolver({
    required this.player,
    this.fallback,
    DateTime Function()? clock,
    this.refreshMargin = const Duration(minutes: 10),
    this.unknownExpiryTtl = const Duration(minutes: 30),
    this.order = ytStreamOrder,
  }) : _clock = clock ?? DateTime.now;

  /// The InnerTube side (normally a [YtMusicApi]).
  final YtPlayerSource player;

  /// The deciphering side (normally [YoutubeExplodeFallback]). May be null,
  /// in which case the explode path is skipped.
  final YtDecipherFallback? fallback;

  /// The order of the stream paths. Defaults to [ytStreamOrder].
  final List<YtStreamPath> order;

  final DateTime Function() _clock;

  /// A cached URL is reused only while it has at least this much life left.
  final Duration refreshMargin;

  /// Used as the expiry when a URL carries no `expire` parameter.
  final Duration unknownExpiryTtl;

  final _cache = <String, YtResolvedStream>{};
  final _inFlight = <String, Future<YtResolvedStream>>{};

  /// A playable stream for [videoId]. Uses the cache unless [forceRefresh].
  ///
  /// Throws [YtException] with friendly text when no stream can be found.
  Future<YtResolvedStream> resolve(
    String videoId, {
    bool forceRefresh = false,
  }) {
    if (!forceRefresh) {
      final cached = _cache[videoId];
      if (cached != null && _isUsable(cached)) return Future.value(cached);
    }
    final pending = _inFlight[videoId];
    if (pending != null) return pending;

    final future = _fetch(videoId).whenComplete(() {
      _inFlight.remove(videoId);
    });
    _inFlight[videoId] = future;
    return future;
  }

  /// Drops the cached URL for [videoId], e.g. after a 403 from the CDN.
  void invalidate(String videoId) {
    _cache.remove(videoId);
  }

  /// Drops every cached URL.
  void clear() => _cache.clear();

  bool _isUsable(YtResolvedStream stream) =>
      stream.expiresAt.isAfter(_clock().add(refreshMargin));

  Future<YtResolvedStream> _fetch(String videoId) async {
    YtException? unavailable;
    YtException? lastError;
    for (final path in order) {
      final YtResolvedStream? stream;
      switch (path) {
        case YtStreamPath.explode:
          stream = await _tryExplode(videoId);
        case YtStreamPath.innertube:
          final outcome = await _tryInnertube(videoId);
          stream = outcome.stream;
          unavailable = outcome.unavailable ?? unavailable;
          lastError = outcome.error ?? lastError;
      }
      if (stream != null) {
        Diagnostics.log(
          'yt',
          '$videoId: ${path.name} OK (${stream.origin.name}, '
          'itag ${stream.itag ?? '?'}, expires ${stream.expiresAt.toIso8601String()})',
        );
        _cache[videoId] = stream;
        return stream;
      }
    }
    throw unavailable ??
        lastError ??
        const YtException(
          'This song could not be loaded right now.',
          retryable: true,
        );
  }

  Future<YtResolvedStream?> _tryExplode(String videoId) async {
    final decipher = fallback;
    if (decipher == null) {
      Diagnostics.log('yt', '$videoId: explode skipped (not configured)');
      return null;
    }
    try {
      final stream = await decipher.audioStream(videoId);
      if (stream == null) {
        Diagnostics.log('yt', '$videoId: explode FAILED (no audio stream)');
      }
      return stream;
    } catch (e, st) {
      Diagnostics.recordError('yt', '$videoId: explode FAILED ($e)', st);
      return null;
    }
  }

  Future<_InnertubeOutcome> _tryInnertube(String videoId) async {
    final YtPlayerResult result;
    try {
      result = await player.player(videoId);
    } on YtException catch (e) {
      Diagnostics.log('yt', '$videoId: innertube FAILED (${e.message})');
      return _InnertubeOutcome(error: e);
    }
    switch (result) {
      case YtStreamInfo(:final format, :final clientName)
          when format.url != null:
        return _InnertubeOutcome(
          stream: YtResolvedStream(
            videoId: videoId,
            url: format.url!,
            origin: _originOf(clientName),
            expiresAt: format.expiresAt ?? _clock().add(unknownExpiryTtl),
            mimeType: format.mimeType,
            itag: format.itag,
            bitrate: format.bitrate,
            contentLength: format.contentLength,
            approxDurationMs: format.approxDurationMs,
          ),
        );
      case YtStreamInfo(:final clientName):
        Diagnostics.log('yt', '$videoId: innertube $clientName gave no URL');
        return _InnertubeOutcome(
          error: const YtException(YtMessages.offline, retryable: true),
        );
      case YtNeedsDecipher(:final clientName, :final itags):
        Diagnostics.log(
          'yt',
          '$videoId: innertube FAILED ($clientName gave only ciphered audio $itags)',
        );
        return _InnertubeOutcome(
          error: const YtException(
            'This song could not be loaded right now.',
            retryable: true,
          ),
        );
      case YtUnavailable(:final reason, :final retryable):
        Diagnostics.log('yt', '$videoId: innertube unavailable ($reason)');
        return _InnertubeOutcome(
          unavailable: YtException(reason, retryable: retryable),
        );
    }
  }

  static YtStreamOrigin _originOf(String clientName) => switch (clientName) {
    'ANDROID_VR' => YtStreamOrigin.androidVr,
    'IOS' => YtStreamOrigin.ios,
    _ => YtStreamOrigin.deciphered,
  };
}

/// What one InnerTube attempt produced: a stream, or why not.
class _InnertubeOutcome {
  const _InnertubeOutcome({this.stream, this.unavailable, this.error});

  final YtResolvedStream? stream;
  final YtException? unavailable;
  final YtException? error;
}
