/// Parsers for `browse` responses: home feed, album, artist and playlist pages,
/// and playlist continuations.
library;

import '../../models.dart';
import 'item_parsers.dart';
import 'json_utils.dart';

/// The home feed (`FEmusic_home`): one [YtShelf] per carousel or shelf that
/// has readable items. Shelves with no items are dropped.
YtHomeFeed parseHome(Object? json) {
  final sections = _sections(json);
  if (sections.isEmpty) {
    logParse('home', missingRoot: true);
    logCounts('home', shelves: 0, items: 0, json: json);
    return YtHomeFeed.empty;
  }
  final shelves = <YtShelf>[];
  var skipped = 0;
  for (final section in sections) {
    final shelf = _shelfOf(section, (n) => skipped += n);
    if (shelf != null) shelves.add(shelf);
  }
  logParse('home', skipped: skipped);
  logCounts(
    'home',
    shelves: shelves.length,
    items: shelves.fold(0, (n, s) => n + s.items.length),
    json: json,
  );
  return YtHomeFeed(shelves: List.unmodifiable(shelves));
}

/// An album page: the album header and its songs. Songs get the album filled
/// in from the page, since the rows do not repeat it.
YtAlbumPage parseAlbumPage(Object? json, {required String browseId}) {
  final header = _header(json, const [
    'musicDetailHeaderRenderer',
    'musicImmersiveHeaderRenderer',
    'musicResponsiveHeaderRenderer',
  ]);
  if (header == null) logParse('album header', missingRoot: true);

  final title = textOf(header?['title']) ?? '';
  final sub = parseSubtitle(runsOf(header?['subtitle']));
  final artists = sub.artists.isNotEmpty
      ? sub.artists
      : parseSubtitle(runsOf(header?['straplineTextOne'])).artists;
  final album = YtAlbum(
    browseId: browseId,
    title: title,
    artists: artists,
    year: sub.year ?? yearIn(textOf(header?['secondSubtitle'])),
    thumbnail: thumbnailOf(header?['thumbnail']),
  );

  final defaultAlbum = YtRef(name: title, browseId: browseId);
  final songs = <YtSong>[];
  var skipped = 0;
  for (final shelf in findAllObjects(json, 'musicShelfRenderer')) {
    for (final row in asMaps(shelf['contents'])) {
      final responsive = asMap(row['musicResponsiveListItemRenderer']);
      if (responsive == null) continue;
      final item = parseResponsiveItem(responsive, defaultAlbum: defaultAlbum);
      if (item is YtSong) {
        songs.add(item);
      } else {
        skipped++;
      }
    }
  }
  logParse('album songs', skipped: skipped);
  return YtAlbumPage(album: album, songs: List.unmodifiable(songs));
}

/// An artist page: the name and thumbnail, then the shelves (top songs,
/// albums, singles, and so on) in page order.
YtArtistPage parseArtistPage(Object? json, {required String browseId}) {
  final header = _header(json, const [
    'musicImmersiveHeaderRenderer',
    'musicVisualHeaderRenderer',
    'musicResponsiveHeaderRenderer',
  ]);
  if (header == null) logParse('artist header', missingRoot: true);

  final artist = YtArtist(
    browseId: browseId,
    name: textOf(header?['title']) ?? '',
    subtitle: textOf(header?['subtitle']),
    thumbnail:
        thumbnailOf(header?['thumbnail']) ??
        thumbnailOf(header?['foregroundThumbnail']),
  );

  final shelves = <YtShelf>[];
  var skipped = 0;
  for (final section in _sections(json)) {
    final shelf = _shelfOf(section, (n) => skipped += n);
    if (shelf != null) shelves.add(shelf);
  }
  logParse('artist shelves', skipped: skipped);
  return YtArtistPage(artist: artist, shelves: List.unmodifiable(shelves));
}

/// A playlist page: the header, the first songs and the continuation token for
/// more. [playlistId] is the id without the `VL` prefix.
YtPlaylistPage parsePlaylistPage(Object? json, {required String playlistId}) {
  final header = _header(json, const [
    'musicEditablePlaylistDetailHeaderRenderer',
    'musicDetailHeaderRenderer',
    'musicResponsiveHeaderRenderer',
    'musicImmersiveHeaderRenderer',
  ]);
  if (header == null) logParse('playlist header', missingRoot: true);

  // The editable header wraps a plain detail header; read that one.
  final detail = asMap(findKey(header, 'musicDetailHeaderRenderer')) ?? header;
  final sub = parseSubtitle(runsOf(detail?['subtitle']));
  final secondSub = parseSubtitle(runsOf(detail?['secondSubtitle']));
  final author = sub.artists.isNotEmpty
      ? sub.artists.first.name
      : (sub.plainTexts.isNotEmpty ? sub.plainTexts.first : null);

  final playlist = YtPlaylist(
    playlistId: playlistId,
    title: textOf(detail?['title']) ?? textOf(header?['title']) ?? '',
    author: author,
    songCount: secondSub.songCount ?? sub.songCount,
    thumbnail: thumbnailOf(detail?['thumbnail']),
  );

  final songs = <YtSong>[];
  String? continuation;
  var skipped = 0;
  final shelves = findAllObjects(json, 'musicPlaylistShelfRenderer');
  final bodies = shelves.isNotEmpty
      ? shelves
      : findAllObjects(json, 'musicShelfRenderer');
  for (final shelf in bodies) {
    final page = _songRows(asMaps(shelf['contents']));
    songs.addAll(page.songs);
    skipped += page.skipped;
    continuation ??= continuationTokenIn(shelf);
  }
  continuation ??= continuationTokenIn(json);
  logParse('playlist songs', skipped: skipped);

  return YtPlaylistPage(
    playlist: playlist,
    songs: List.unmodifiable(songs),
    continuation: continuation,
  );
}

/// The next page of playlist songs (`browse` with a continuation token).
YtSongsPage parsePlaylistContinuation(Object? json) {
  final appended = asMaps(
    dig(json, const [
      'onResponseReceivedActions',
      0,
      'appendContinuationItemsAction',
      'continuationItems',
    ]),
  );
  final shelfContinuation = asMap(
    dig(json, const ['continuationContents', 'musicPlaylistShelfContinuation']),
  );
  final rows = appended.isNotEmpty
      ? appended
      : asMaps(shelfContinuation?['contents']);
  if (rows.isEmpty && shelfContinuation == null) {
    logParse('playlist continuation', missingRoot: true);
    return YtSongsPage.empty;
  }
  final page = _songRows(rows);
  logParse('playlist continuation', skipped: page.skipped);
  return YtSongsPage(
    songs: List.unmodifiable(page.songs),
    continuation:
        continuationTokenIn(rows) ?? continuationTokenIn(shelfContinuation),
  );
}

// ---------------------------------------------------------------------------

/// The section list of a browse page: the top-level path first, then a search.
List<JsonMap> _sections(Object? json) {
  final direct = asMaps(
    dig(json, const [
      'contents',
      'singleColumnBrowseResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]),
  );
  if (direct.isNotEmpty) return direct;
  final twoColumn = asMaps(
    dig(json, const [
      'contents',
      'twoColumnBrowseResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]),
  );
  if (twoColumn.isNotEmpty) return twoColumn;
  return asMaps(asMap(findKey(json, 'sectionListRenderer'))?['contents']);
}

/// A carousel (musicCarouselShelfRenderer) or a plain shelf (musicShelfRenderer)
/// as a [YtShelf], or null when it has no readable items.
YtShelf? _shelfOf(JsonMap section, void Function(int skipped) addSkipped) {
  final carousel = asMap(section['musicCarouselShelfRenderer']);
  if (carousel != null) {
    final title =
        textOf(
          dig(carousel, const [
            'header',
            'musicCarouselShelfBasicHeaderRenderer',
            'title',
          ]),
        ) ??
        '';
    final items = _items(asMaps(carousel['contents']), addSkipped);
    return items.isEmpty ? null : YtShelf(title: title, items: items);
  }
  final shelf =
      asMap(section['musicShelfRenderer']) ??
      asMap(section['musicImmersiveCarouselShelfRenderer']);
  if (shelf != null) {
    final title = textOf(shelf['title']) ?? '';
    final items = _items(asMaps(shelf['contents']), addSkipped);
    return items.isEmpty ? null : YtShelf(title: title, items: items);
  }
  return null;
}

/// Items of a carousel or shelf: two-row cards or responsive rows.
List<YtItem> _items(List<JsonMap> entries, void Function(int) addSkipped) {
  final out = <YtItem>[];
  var skipped = 0;
  for (final entry in entries) {
    final twoRow = asMap(entry['musicTwoRowItemRenderer']);
    final responsive = asMap(entry['musicResponsiveListItemRenderer']);
    final YtItem? item;
    if (twoRow != null) {
      item = parseTwoRowItem(twoRow);
    } else if (responsive != null) {
      item = parseResponsiveItem(responsive);
    } else {
      continue;
    }
    if (item != null) {
      out.add(item);
    } else {
      skipped++;
    }
  }
  addSkipped(skipped);
  return out;
}

/// Songs from responsive rows, with the count of rows that could not be read.
({List<YtSong> songs, int skipped}) _songRows(List<JsonMap> entries) {
  final songs = <YtSong>[];
  var skipped = 0;
  for (final entry in entries) {
    final responsive = asMap(entry['musicResponsiveListItemRenderer']);
    if (responsive == null) continue;
    final item = parseResponsiveItem(responsive);
    if (item is YtSong) {
      songs.add(item);
    } else {
      skipped++;
    }
  }
  return (songs: songs, skipped: skipped);
}

/// The first header found under [keys], in order.
JsonMap? _header(Object? json, List<String> keys) {
  for (final key in keys) {
    final found = asMap(findKey(json, key));
    if (found != null) return found;
  }
  return null;
}

/// A page of songs from a list shelf with no playlist header: liked music
/// (`FEmusic_liked_videos`) and history (`FEmusic_history`, one shelf per day).
/// Songs from all shelves, in page order, and the continuation token.
YtSongsPage parseSongsPage(Object? json) {
  final shelves = findAllObjects(json, 'musicPlaylistShelfRenderer');
  final bodies = shelves.isNotEmpty
      ? shelves
      : findAllObjects(json, 'musicShelfRenderer');
  if (bodies.isEmpty) {
    logParse('song list', missingRoot: true);
    return YtSongsPage.empty;
  }
  final songs = <YtSong>[];
  String? continuation;
  var skipped = 0;
  for (final shelf in bodies) {
    final page = _songRows(asMaps(shelf['contents']));
    songs.addAll(page.songs);
    skipped += page.skipped;
    continuation ??= continuationTokenIn(shelf);
  }
  continuation ??= continuationTokenIn(json);
  logParse('song list', skipped: skipped);
  return YtSongsPage(
    songs: List.unmodifiable(songs),
    continuation: continuation,
  );
}
