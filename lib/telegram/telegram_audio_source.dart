// just_audio marks StreamAudioSource and StreamAudioResponse experimental; the
// API is the one this feature is built on, so the notice is expected here.
// ignore_for_file: experimental_member_use

import 'dart:math';

import 'package:just_audio/just_audio.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import 'download_service.dart';

/// Plays a Telegram track while TDLib is still downloading it.
///
/// just_audio's local proxy asks for byte ranges. Each request starts TDLib's
/// download at the requested offset (so a seek moves the download window) and
/// streams the bytes that are on disk, waiting for the rest.
class TelegramAudioSource extends StreamAudioSource {
  TelegramAudioSource(this.track, this.downloads, {super.tag});

  final Track track;
  final DownloadService downloads;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final s = start ?? 0;
    Diagnostics.log(
      'stream',
      'request ${track.id} start=$s end=${end ?? 'open'}',
    );
    final file = await downloads.startStreaming(track, offset: s);
    final total = file.expectedSize > 0
        ? file.expectedSize
        : (file.size > 0 ? file.size : track.fileSize);
    final from = min(s, total);
    final to = min(max(end ?? total, from), total);
    Diagnostics.log(
      'stream',
      'respond ${track.id} bytes $from-$to of $total',
    );
    return StreamAudioResponse(
      rangeRequestsSupported: true,
      sourceLength: total,
      contentLength: to - from,
      offset: from,
      contentType: track.mimeType.isNotEmpty ? track.mimeType : 'audio/mpeg',
      stream: downloads.readRange(track, from, to),
    );
  }
}
