/// Parsers for the item renderers shared by search, browse, next and player
/// pages: musicResponsiveListItemRenderer, musicTwoRowItemRenderer,
/// playlistPanelVideoRenderer and musicCardShelfRenderer.
///
/// Every function returns null for an item it cannot read. None throw.
library;

import '../../models.dart';
import 'json_utils.dart';

/// Words InnerTube puts in the subtitle to say what kind of thing it is.
const _typeLabels = {
  'song',
  'songs',
  'video',
  'videos',
  'album',
  'single',
  'ep',
  'playlist',
  'artist',
  'profile',
  'episode',
  'podcast',
  'show',
  'mixtape',
  'compilation',
  'audiobook',
  'channel',
};

const _separators = {'•', '·', '-', '–', '|'};

/// A musicResponsiveListItemRenderer: a row in search, album, playlist and
/// artist shelves. [defaultAlbum] fills in the album on album pages, where
/// the rows do not repeat it.
YtItem? parseResponsiveItem(JsonMap item, {YtRef? defaultAlbum}) {
  final columns = asMaps(item['flexColumns']);
  final titleRuns = runsOf(
    dig(columns, const [
      0,
      'musicResponsiveListItemFlexColumnRenderer',
      'text',
    ]),
  );
  final subtitleRuns = columns.length > 1
      ? runsOf(
          dig(columns[1], const [
            'musicResponsiveListItemFlexColumnRenderer',
            'text',
          ]),
        )
      : const <JsonMap>[];
  final titleRun = titleRuns.isEmpty ? null : titleRuns.first;

  final videoId =
      asString(dig(item, const ['playlistItemData', 'videoId'])) ??
      _watchVideoId(titleRun) ??
      _watchVideoId(item) ??
      asString(
        dig(item, const [
          'overlay',
          'musicItemThumbnailOverlayRenderer',
          'content',
          'musicPlayButtonRenderer',
          'playNavigationEndpoint',
          'watchEndpoint',
          'videoId',
        ]),
      );
  final browseId = _browseId(titleRun) ?? _browseId(item);

  final fixedDuration = parseDurationMs(
    textOf(
      dig(item, const [
        'fixedColumns',
        0,
        'musicResponsiveListItemFixedColumnRenderer',
        'text',
      ]),
    ),
  );

  return buildItem(
    videoId: videoId,
    browseId: browseId,
    pageType: _pageType(titleRun) ?? _pageType(item),
    title: _joinRuns(titleRuns),
    subtitleRuns: subtitleRuns,
    thumbnail: thumbnailOf(item['thumbnail']),
    durationMs: fixedDuration,
    explicit: hasExplicitBadge(item['badges']),
    defaultAlbum: defaultAlbum,
  );
}

/// A musicTwoRowItemRenderer: a card in a home or artist carousel.
YtItem? parseTwoRowItem(JsonMap item) {
  final titleRuns = runsOf(item['title']);
  final titleRun = titleRuns.isEmpty ? null : titleRuns.first;
  final nav = asMap(item['navigationEndpoint']);
  return buildItem(
    videoId:
        _watchVideoId(nav) ??
        _watchVideoId(titleRun) ??
        asString(
          dig(item, const [
            'thumbnailOverlay',
            'musicItemThumbnailOverlayRenderer',
            'content',
            'musicPlayButtonRenderer',
            'playNavigationEndpoint',
            'watchEndpoint',
            'videoId',
          ]),
        ),
    browseId: _browseId(nav) ?? _browseId(titleRun),
    pageType: _pageType(nav) ?? _pageType(titleRun),
    title: textOf(item['title']) ?? '',
    subtitleRuns: runsOf(item['subtitle']),
    thumbnail:
        thumbnailOf(item['thumbnailRenderer']) ??
        thumbnailOf(item['thumbnail']),
    explicit: hasExplicitBadge(item['badges']),
  );
}

/// A playlistPanelVideoRenderer: one row of the watch-next queue.
YtSong? parsePlaylistPanelVideo(JsonMap renderer) {
  final videoId =
      asString(renderer['videoId']) ??
      _watchVideoId(asMap(renderer['navigationEndpoint']));
  if (videoId == null) return null;
  final title = textOf(renderer['title']);
  if (title == null) return null;
  final item = buildItem(
    videoId: videoId,
    title: title,
    subtitleRuns: runsOf(renderer['longBylineText']).isNotEmpty
        ? runsOf(renderer['longBylineText'])
        : runsOf(renderer['shortBylineText']),
    thumbnail: thumbnailOf(renderer['thumbnail']),
    durationMs: parseDurationMs(textOf(renderer['lengthText'])),
    explicit: hasExplicitBadge(renderer['badges']),
  );
  return item is YtSong ? item : null;
}

/// The song rows of a watch-next queue entry, which may be wrapped in
/// playlistPanelVideoWrapperRenderer.
YtSong? parsePanelEntry(JsonMap entry) {
  final direct = asMap(entry['playlistPanelVideoRenderer']);
  if (direct != null) return parsePlaylistPanelVideo(direct);
  final wrapped = mapAt(entry, const [
    'playlistPanelVideoWrapperRenderer',
    'primaryRenderer',
    'playlistPanelVideoRenderer',
  ]);
  return wrapped == null ? null : parsePlaylistPanelVideo(wrapped);
}

/// The top-result card of a search (musicCardShelfRenderer).
YtItem? parseCardShelf(JsonMap card) {
  final titleRuns = runsOf(card['title']);
  final titleRun = titleRuns.isEmpty ? null : titleRuns.first;
  final onTap = asMap(card['onTap']);
  return buildItem(
    videoId: _watchVideoId(onTap) ?? _watchVideoId(titleRun),
    browseId: _browseId(onTap) ?? _browseId(titleRun),
    pageType: _pageType(onTap) ?? _pageType(titleRun),
    title: textOf(card['title']) ?? '',
    subtitleRuns: runsOf(card['subtitle']),
    thumbnail: thumbnailOf(card['thumbnail']),
    explicit: hasExplicitBadge(card['subtitleBadges']),
  );
}

/// Turns the pieces of a row into a typed item, or null when it has neither a
/// video id nor a browse id, or no title.
///
/// Rules: a video id makes a song; otherwise the browse id decides between
/// album (`MPRE`, `OLAK5uy`), artist (`UC`) and playlist (`VL`, `PL`,
/// `RDCLAK`). The page type is a fallback when the id is unknown.
YtItem? buildItem({
  String? videoId,
  String? browseId,
  String? pageType,
  required String title,
  List<JsonMap> subtitleRuns = const [],
  String? thumbnail,
  int? durationMs,
  bool explicit = false,
  YtRef? defaultAlbum,
}) {
  final name = title.trim();
  if (name.isEmpty) return null;
  final sub = parseSubtitle(subtitleRuns);

  if (videoId != null && videoId.isNotEmpty) {
    final plainArtist = sub.plainTexts.where(
      (t) => !RegExp(r'view|play', caseSensitive: false).hasMatch(t),
    );
    final artists = sub.artists.isNotEmpty
        ? sub.artists
        : (plainArtist.isNotEmpty
              ? [YtRef(name: plainArtist.first)]
              : const <YtRef>[]);
    return YtSong(
      videoId: videoId,
      title: name,
      artists: artists,
      album: sub.album ?? defaultAlbum,
      durationMs: sub.durationMs ?? durationMs,
      thumbnail: thumbnail,
      explicit: explicit,
    );
  }

  if (browseId == null || browseId.isEmpty) return null;
  switch (_kindOf(browseId, pageType)) {
    case _Kind.album:
      return YtAlbum(
        browseId: browseId,
        title: name,
        artists: sub.artists,
        year: sub.year,
        thumbnail: thumbnail,
      );
    case _Kind.artist:
      return YtArtist(
        browseId: browseId,
        name: name,
        subtitle: sub.plainTexts.isEmpty ? null : sub.plainTexts.join(' • '),
        thumbnail: thumbnail,
      );
    case _Kind.playlist:
      final author = sub.artists.isNotEmpty
          ? sub.artists.first.name
          : (sub.plainTexts.isNotEmpty ? sub.plainTexts.first : null);
      return YtPlaylist(
        playlistId: _stripVl(browseId),
        title: name,
        author: author,
        songCount: sub.songCount,
        thumbnail: thumbnail,
      );
    case null:
      return null;
  }
}

/// What the subtitle of a row says, split into parts.
class YtSubtitle {
  const YtSubtitle({
    this.artists = const [],
    this.album,
    this.year,
    this.durationMs,
    this.songCount,
    this.typeLabel,
    this.plainTexts = const [],
  });

  final List<YtRef> artists;
  final YtRef? album;
  final String? year;
  final int? durationMs;
  final int? songCount;

  /// "Song", "Album", "Playlist"... when shown.
  final String? typeLabel;

  /// Text parts that are neither links nor known labels, e.g. "1.2M plays".
  final List<String> plainTexts;
}

/// Splits a subtitle into artists, album, year, duration and so on. Parts are
/// separated by bullet runs. A part with links uses its links; a plain part is
/// matched against the duration, year, count and type-label patterns.
YtSubtitle parseSubtitle(List<JsonMap> runs) {
  final artists = <YtRef>[];
  YtRef? album;
  String? year;
  int? durationMs;
  int? songCount;
  String? typeLabel;
  final plain = <String>[];

  for (final segment in _segments(runs)) {
    final linked = segment.where((r) => _browseId(r) != null).toList();
    if (linked.isNotEmpty) {
      for (final run in linked) {
        final id = _browseId(run)!;
        final name = runText(run).trim();
        if (name.isEmpty) continue;
        switch (_kindOf(id, _pageType(run))) {
          case _Kind.album:
            album ??= YtRef(name: name, browseId: id);
          case _Kind.artist:
            artists.add(YtRef(name: name, browseId: id));
          case _Kind.playlist:
          case null:
            plain.add(name);
        }
      }
      continue;
    }

    final text = segment.map(runText).join().trim();
    if (text.isEmpty) continue;
    if (_typeLabels.contains(text.toLowerCase())) {
      typeLabel ??= text;
    } else if (_durationPattern.hasMatch(text)) {
      durationMs ??= parseDurationMs(text);
    } else if (RegExp(r'^(19|20)\d{2}$').hasMatch(text)) {
      year ??= text;
    } else if (songCountIn(text) != null) {
      songCount ??= songCountIn(text);
    } else {
      plain.add(text);
    }
  }

  return YtSubtitle(
    artists: artists,
    album: album,
    year: year,
    durationMs: durationMs,
    songCount: songCount,
    typeLabel: typeLabel,
    plainTexts: plain,
  );
}

final _durationPattern = RegExp(r'^\d{1,2}(:\d{2}){1,2}$');

enum _Kind { album, artist, playlist }

_Kind? _kindOf(String browseId, String? pageType) {
  switch (pageType) {
    case 'MUSIC_PAGE_TYPE_ARTIST':
    case 'MUSIC_PAGE_TYPE_USER_CHANNEL':
      return _Kind.artist;
    case 'MUSIC_PAGE_TYPE_ALBUM':
    case 'MUSIC_PAGE_TYPE_AUDIOBOOK':
      return _Kind.album;
    case 'MUSIC_PAGE_TYPE_PLAYLIST':
      return _Kind.playlist;
  }
  if (browseId.startsWith('UC')) return _Kind.artist;
  if (browseId.startsWith('MPRE') || browseId.startsWith('OLAK5uy')) {
    return _Kind.album;
  }
  if (browseId.startsWith('VL') ||
      browseId.startsWith('PL') ||
      browseId.startsWith('RDCLAK')) {
    return _Kind.playlist;
  }
  return null;
}

String _joinRuns(List<JsonMap> runs) => runs.map(runText).join().trim();

String _stripVl(String browseId) =>
    browseId.startsWith('VL') ? browseId.substring(2) : browseId;

/// Segments of runs, cut at bullet separators. Whitespace-only runs are
/// ignored.
List<List<JsonMap>> _segments(List<JsonMap> runs) {
  final out = <List<JsonMap>>[];
  var current = <JsonMap>[];
  for (final run in runs) {
    final text = runText(run).trim();
    if (text.isEmpty && _browseId(run) == null) continue;
    if (_separators.contains(text)) {
      if (current.isNotEmpty) out.add(current);
      current = <JsonMap>[];
      continue;
    }
    current.add(run);
  }
  if (current.isNotEmpty) out.add(current);
  return out;
}

/// The video id a navigation node or text run points at, or null.
String? _watchVideoId(Object? node) {
  final map = asMap(node);
  if (map == null) return null;
  return asString(
        dig(map, const ['navigationEndpoint', 'watchEndpoint', 'videoId']),
      ) ??
      asString(dig(map, const ['watchEndpoint', 'videoId'])) ??
      asString(map['videoId']);
}

/// The browse id a navigation node or text run points at, or null.
String? _browseId(Object? node) {
  final map = asMap(node);
  if (map == null) return null;
  return asString(
        dig(map, const ['navigationEndpoint', 'browseEndpoint', 'browseId']),
      ) ??
      asString(dig(map, const ['browseEndpoint', 'browseId']));
}

String? _pageType(Object? node) {
  final map = asMap(node);
  if (map == null) return null;
  return asString(
        dig(map, const [
          'navigationEndpoint',
          'browseEndpoint',
          'browseEndpointContextSupportedConfigs',
          'browseEndpointContextMusicConfig',
          'pageType',
        ]),
      ) ??
      asString(
        dig(map, const [
          'browseEndpoint',
          'browseEndpointContextSupportedConfigs',
          'browseEndpointContextMusicConfig',
          'pageType',
        ]),
      );
}
