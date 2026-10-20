/// Parsers for `search` and `music/get_search_suggestions` responses.
library;

import '../../models.dart';
import 'item_parsers.dart';
import 'json_utils.dart';

/// Search results from a `search` response. Items are sorted into lists by
/// their type, so the same parser works for every filter. Duplicates (the top
/// result card repeats a song row) are dropped.
YtSearchResult parseSearch(Object? json) {
  final sections = asMaps(
    dig(json, const [
      'contents',
      'tabbedSearchResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]),
  );
  final roots = sections.isNotEmpty
      ? sections
      : asMaps(
          dig(json, const ['contents', 'sectionListRenderer', 'contents']),
        );
  if (roots.isEmpty) {
    logParse('search', missingRoot: true);
    logCounts('search', items: 0, json: json);
    return YtSearchResult.empty;
  }

  final bucket = _ResultBucket();
  var skipped = 0;

  void addEntries(List<JsonMap> entries) {
    for (final entry in entries) {
      final responsive = asMap(entry['musicResponsiveListItemRenderer']);
      final item = responsive == null ? null : parseResponsiveItem(responsive);
      if (item != null) {
        bucket.add(item);
      } else if (responsive != null) {
        skipped++;
      }
    }
  }

  for (final section in roots) {
    final shelf = asMap(section['musicShelfRenderer']);
    if (shelf != null) {
      addEntries(asMaps(shelf['contents']));
      continue;
    }
    final card = asMap(section['musicCardShelfRenderer']);
    if (card != null) {
      final top = parseCardShelf(card);
      if (top != null) {
        bucket.add(top);
      } else {
        skipped++;
      }
      addEntries(asMaps(card['contents']));
      continue;
    }
    final itemSection = asMap(section['itemSectionRenderer']);
    if (itemSection != null) {
      for (final inner in asMaps(itemSection['contents'])) {
        final innerShelf = asMap(inner['musicShelfRenderer']);
        if (innerShelf != null) addEntries(asMaps(innerShelf['contents']));
      }
    }
  }

  logParse('search', skipped: skipped);
  final result = bucket.toResult();
  logCounts(
    'search',
    items: result.songs.length +
        result.albums.length +
        result.artists.length +
        result.playlists.length,
    json: json,
  );
  return result;
}

/// Suggestion strings for a partial query, in the order YouTube gives them.
/// Empty when there are none.
List<String> parseSearchSuggestions(Object? json) {
  final out = <String>[];
  final seen = <String>{};
  for (final section in asMaps(dig(json, const ['contents']))) {
    final rows = asMaps(
      dig(section, const ['searchSuggestionsSectionRenderer', 'contents']),
    );
    for (final row in rows) {
      final text = textOf(
        dig(row, const ['searchSuggestionRenderer', 'suggestion']),
      );
      if (text != null && seen.add(text.toLowerCase())) out.add(text);
    }
  }
  return out;
}

class _ResultBucket {
  final _songs = <YtSong>[];
  final _albums = <YtAlbum>[];
  final _artists = <YtArtist>[];
  final _playlists = <YtPlaylist>[];
  final _seen = <String>{};

  void add(YtItem item) {
    switch (item) {
      case YtSong():
        if (_seen.add('song:${item.videoId}')) _songs.add(item);
      case YtAlbum():
        if (_seen.add('album:${item.browseId}')) _albums.add(item);
      case YtArtist():
        if (_seen.add('artist:${item.browseId}')) _artists.add(item);
      case YtPlaylist():
        if (_seen.add('playlist:${item.playlistId}')) _playlists.add(item);
    }
  }

  YtSearchResult toResult() => YtSearchResult(
    songs: List.unmodifiable(_songs),
    albums: List.unmodifiable(_albums),
    artists: List.unmodifiable(_artists),
    playlists: List.unmodifiable(_playlists),
  );
}
