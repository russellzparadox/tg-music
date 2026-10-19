/// Parser for the `player` endpoint: audio-only stream formats.
library;

import '../../models.dart';
import 'json_utils.dart';

/// The audio formats of a `player` response, as a [YtPlayerResult].
///
/// - A direct (unciphered) audio URL gives [YtStreamInfo] with the best format
///   from [pickAudioFormat].
/// - Audio formats that only carry a `signatureCipher` give [YtNeedsDecipher].
/// - Anything else (not playable, login needed, no audio) gives
///   [YtUnavailable] with friendly text.
///
/// [clientName] is only recorded in the result.
YtPlayerResult parsePlayerResponse(Object? json, {required String clientName}) {
  final status = asString(dig(json, const ['playabilityStatus', 'status']));
  final streaming = asMap(dig(json, const ['streamingData']));

  if (status != null && status != 'OK' && streaming == null) {
    return YtUnavailable(
      reason:
          asString(dig(json, const ['playabilityStatus', 'reason'])) ??
          textOf(dig(json, const ['playabilityStatus', 'reason'])) ??
          _friendlyStatus(status),
      retryable: status == 'ERROR',
    );
  }
  if (streaming == null) {
    return const YtUnavailable(
      reason: 'YouTube Music returned no streams for this song.',
      retryable: true,
    );
  }

  final lengthMs = _lengthMs(json);
  final audio = <YtAudioFormat>[];
  var skipped = 0;
  for (final raw in asMaps(streaming['adaptiveFormats'])) {
    final mime = asString(raw['mimeType']);
    if (mime == null || !mime.startsWith('audio/')) continue;
    final format = _format(raw, mime, lengthMs);
    if (format == null) {
      skipped++;
    } else {
      audio.add(format);
    }
  }
  logParse('player formats ($clientName)', skipped: skipped);

  final direct = audio.where((f) => f.url != null).toList();
  if (direct.isNotEmpty) {
    return YtStreamInfo(
      format: pickAudioFormat(direct),
      clientName: clientName,
    );
  }
  if (audio.isNotEmpty) {
    return YtNeedsDecipher(
      clientName: clientName,
      itags: audio.map((f) => f.itag).toList(),
    );
  }
  return const YtUnavailable(reason: 'This song has no audio streams.');
}

/// The format to play from [direct] (all with a URL): itag 251 (Opus), then
/// 140 (AAC in m4a), then the highest bitrate. Throws [StateError] on an empty
/// list, so callers pass a non-empty list.
YtAudioFormat pickAudioFormat(List<YtAudioFormat> direct) {
  for (final itag in const [251, 140]) {
    for (final format in direct) {
      if (format.itag == itag) return format;
    }
  }
  final sorted = List.of(direct)
    ..sort((a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0));
  return sorted.first;
}

/// The expiry from a stream URL's `expire` parameter (unix seconds), or null.
DateTime? expiryOfUrl(String url) {
  final seconds = int.tryParse(
    Uri.tryParse(url)?.queryParameters['expire'] ?? '',
  );
  if (seconds == null) return null;
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
}

YtAudioFormat? _format(JsonMap raw, String mime, int? lengthMs) {
  final itag = asInt(raw['itag']);
  if (itag == null) return null;
  final url = asString(raw['url']);
  return YtAudioFormat(
    itag: itag,
    mimeType: mime,
    bitrate: asInt(raw['bitrate']) ?? asInt(raw['averageBitrate']),
    contentLength: asInt(raw['contentLength']),
    approxDurationMs: asInt(raw['approxDurationMs']) ?? lengthMs,
    url: url,
    expiresAt: url == null ? null : expiryOfUrl(url),
  );
}

int? _lengthMs(Object? json) {
  final seconds = asInt(dig(json, const ['videoDetails', 'lengthSeconds']));
  return seconds == null ? null : seconds * 1000;
}

String _friendlyStatus(String status) => switch (status) {
  'LOGIN_REQUIRED' => 'This song needs a signed-in YouTube account.',
  'UNPLAYABLE' => 'This song cannot be played.',
  'LIVE_STREAM_OFFLINE' => 'This live stream is offline.',
  'ERROR' => 'YouTube Music could not load this song.',
  _ => 'This song cannot be played right now.',
};
