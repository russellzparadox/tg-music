import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'innertube/parsers/player_parser.dart' show expiryOfUrl;
import 'stream_resolver.dart';

/// [YtDecipherFallback] backed by `youtube_explode_dart`. Its stream manifest
/// includes deciphered URLs, which the InnerTube player does not always give.
///
/// Picks the same format as the player: itag 251, then 140, then the highest
/// bitrate audio-only stream.
class YoutubeExplodeFallback implements YtDecipherFallback {
  YoutubeExplodeFallback({YoutubeExplode? explode, DateTime Function()? clock})
    : _explode = explode ?? YoutubeExplode(),
      _clock = clock ?? DateTime.now;

  final YoutubeExplode _explode;
  final DateTime Function() _clock;

  /// Used as the expiry when the URL carries no `expire` parameter.
  static const Duration unknownExpiryTtl = Duration(minutes: 30);

  @override
  Future<YtResolvedStream?> audioStream(String videoId) async {
    final manifest = await _explode.videos.streamsClient.getManifest(videoId);
    final audio = manifest.audioOnly.toList();
    if (audio.isEmpty) return null;

    final chosen = _pick(audio);
    final url = chosen.url.toString();
    return YtResolvedStream(
      videoId: videoId,
      url: url,
      origin: YtStreamOrigin.deciphered,
      expiresAt: expiryOfUrl(url) ?? _clock().add(unknownExpiryTtl),
      mimeType:
          '${chosen.container.name == 'webm' ? 'audio/webm' : 'audio/mp4'}; '
          'codecs="${chosen.audioCodec}"',
      itag: chosen.tag,
      bitrate: chosen.bitrate.bitsPerSecond,
      contentLength: chosen.size.totalBytes,
    );
  }

  /// Releases the underlying HTTP client.
  void close() => _explode.close();

  static AudioOnlyStreamInfo _pick(List<AudioOnlyStreamInfo> audio) {
    for (final itag in const [251, 140]) {
      for (final stream in audio) {
        if (stream.tag == itag) return stream;
      }
    }
    return audio.reduce(
      (a, b) => a.bitrate.bitsPerSecond >= b.bitrate.bitsPerSecond ? a : b,
    );
  }
}
