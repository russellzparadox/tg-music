/// Parser for the `next` endpoint (up next, radio), first page and
/// continuation.
library;

import '../../models.dart';
import 'item_parsers.dart';
import 'json_utils.dart';

/// Songs of a watch-next queue, in play order, with the continuation token
/// for the next page.
///
/// Accepts the first-page shapes (a watch-next tab, or the two-column
/// layout) and the continuation shapes (`continuationContents` or
/// `onResponseReceivedEndpoints`). The seed song is kept at its place in the
/// queue, so callers that already play it may skip the first entry.
YtRadio parseNext(Object? json) {
  final panel = _panel(json);
  if (panel != null) {
    return YtRadio(
      songs: _songs(asMaps(panel['contents'])),
      continuation: continuationTokenIn(panel),
    );
  }

  final appended = asMaps(
    dig(json, const [
      'onResponseReceivedEndpoints',
      0,
      'appendContinuationItemsAction',
      'continuationItems',
    ]),
  );
  if (appended.isNotEmpty) {
    return YtRadio(
      songs: _songs(appended),
      continuation: continuationTokenIn(appended),
    );
  }

  logParse('next', missingRoot: true);
  return YtRadio.empty;
}

JsonMap? _panel(Object? json) {
  final candidates = <Object?>[
    dig(json, const [
      'contents',
      'singleColumnMusicWatchNextResultsRenderer',
      'tabbedRenderer',
      'watchNextTabbedResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'musicQueueRenderer',
      'content',
      'playlistPanelRenderer',
    ]),
    dig(json, const [
      'contents',
      'twoColumnWatchNextResults',
      'playlist',
      'playlist',
    ]),
    dig(json, const ['continuationContents', 'playlistPanelContinuation']),
  ];
  for (final candidate in candidates) {
    final map = asMap(candidate);
    if (map != null) return map;
  }
  return asMap(findKey(json, 'playlistPanelRenderer'));
}

List<YtSong> _songs(List<JsonMap> entries) {
  final out = <YtSong>[];
  var skipped = 0;
  for (final entry in entries) {
    final song = parsePanelEntry(entry);
    if (song != null) {
      out.add(song);
    } else if (asMap(entry['playlistPanelVideoRenderer']) != null ||
        asMap(entry['playlistPanelVideoWrapperRenderer']) != null) {
      skipped++;
    }
  }
  logParse('next', skipped: skipped);
  return out;
}
