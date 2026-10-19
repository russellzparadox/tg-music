import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../data/export_dao.dart';
import '../export/lyrics_tagger.dart';
import '../export/media_export_service.dart';
import '../lyrics/lyrics_service.dart';
import 'lyrics_providers.dart';
import 'youtube_providers.dart';
import 'providers.dart';

final exportDaoProvider = Provider<ExportDao>(
  (ref) => ExportDao(ref.watch(repositoryProvider)),
);

final mediaExportServiceProvider = Provider<MediaExportService>(
  (ref) => MediaExportService(
    ref.watch(downloadServiceProvider),
    ref.watch(exportDaoProvider),
    lyricsFor: (track, {required allowNetwork}) => exportLyricsFor(
      ref.read(lyricsServiceProvider),
      track,
      allowNetwork: allowNetwork,
    ),
    downloadYoutube: (track) => ref.read(ytPlaybackProvider).download(track),
  ),
);

/// The lyrics to tag a saved copy with: stored ones first (with the user's
/// timing shift applied), and a bounded online lookup when [allowNetwork].
/// Never throws; null means save the file untagged.
Future<TagLyrics?> exportLyricsFor(
  LyricsService service,
  Track track, {
  required bool allowNetwork,
}) async {
  try {
    final Lyrics? found = allowNetwork
        ? await service.lyricsFor(track).timeout(const Duration(seconds: 15))
        : await service.cachedLyrics(track.id);
    if (found == null || found.instrumental) return null;
    final offset = await service.dao.offsetMs(track.id);
    final tag = TagLyrics(
      lines: found.lines,
      plain: found.plain,
    ).shifted(offset);
    return tag.isEmpty ? null : tag;
  } catch (_) {
    return null;
  }
}
