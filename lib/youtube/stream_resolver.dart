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
/// Order: the InnerTube player (ANDROID_VR, then IOS, inside [YtPlayerSource]);
/// if both only gave ciphered URLs, the [YtDecipherFallback]. Concurrent calls
/// for one video share a single request.
///
/// When playback gets a 403, call [invalidate] and resolve again.
class YtStreamResolver {
  YtStreamResolver({
    required this.player,
    this.fallback,
    DateTime Function()? clock,
    this.refreshMargin = const Duration(minutes: 10),
    this.unknownExpiryTtl = const Duration(minutes: 30),
  }) : _clock = clock ?? DateTime.now;

  /// The InnerTube side (normally a [YtMusicApi]).
  final YtPlayerSource player;

  /// Used only when [player] gives ciphered URLs. May be null.
  final YtDecipherFallback? fallback;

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
    final result = await player.player(videoId);
    final YtResolvedStream stream;
    switch (result) {
      case YtStreamInfo(:final format, :final clientName)
          when format.url != null:
        stream = YtResolvedStream(
          videoId: videoId,
          url: format.url!,
          origin: _originOf(clientName),
          expiresAt: format.expiresAt ?? _clock().add(unknownExpiryTtl),
          mimeType: format.mimeType,
          itag: format.itag,
          bitrate: format.bitrate,
          contentLength: format.contentLength,
          approxDurationMs: format.approxDurationMs,
        );
      case YtStreamInfo():
        throw const YtException(YtMessages.offline, retryable: true);
      case YtNeedsDecipher(:final clientName, :final itags):
        Diagnostics.log(
          'yt',
          '$videoId: $clientName gave only ciphered audio $itags, deciphering',
        );
        stream = await _decipher(videoId);
      case YtUnavailable(:final reason, :final retryable):
        throw YtException(reason, retryable: retryable);
    }
    _cache[videoId] = stream;
    return stream;
  }

  Future<YtResolvedStream> _decipher(String videoId) async {
    final decipher = fallback;
    if (decipher == null) {
      throw const YtException(
        'This song cannot be played right now.',
        retryable: true,
      );
    }
    try {
      final stream = await decipher.audioStream(videoId);
      if (stream != null) return stream;
    } catch (e, st) {
      Diagnostics.recordError('yt', e, st);
    }
    throw const YtException(
      'This song could not be loaded right now.',
      retryable: true,
    );
  }

  static YtStreamOrigin _originOf(String clientName) => switch (clientName) {
    'ANDROID_VR' => YtStreamOrigin.androidVr,
    'IOS' => YtStreamOrigin.ios,
    _ => YtStreamOrigin.deciphered,
  };
}
