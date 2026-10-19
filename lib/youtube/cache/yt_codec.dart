/// JSON for the offline cache of YouTube Music pages (see YtCacheDao): home
/// feed, library lists and account. Encoding never throws; decoding returns
/// null for anything it cannot read, so a damaged cache entry is ignored.
library;

import 'dart:convert';

import '../auth/yt_session.dart';
import '../models.dart';

Object? _ref(YtRef? r) =>
    r == null ? null : {'n': r.name, if (r.browseId != null) 'b': r.browseId};

YtRef? _readRef(Object? v) {
  if (v is! Map) return null;
  final name = v['n'];
  if (name is! String) return null;
  final b = v['b'];
  return YtRef(name: name, browseId: b is String ? b : null);
}

List<YtRef> _readRefs(Object? v) => v is List
    ? [
        for (final e in v) ?_readRef(e),
      ]
    : const [];

String? _str(Object? v) => v is String ? v : null;

int? _int(Object? v) => v is int ? v : null;

Map<String, Object?> _encodeItem(YtItem item) => switch (item) {
  YtSong s => {
    'k': 's',
    'id': s.videoId,
    't': s.title,
    'ar': [for (final a in s.artists) _ref(a)],
    'al': ?_ref(s.album),
    'd': ?s.durationMs,
    'th': ?s.thumbnail,
    if (s.explicit) 'e': true,
  },
  YtAlbum a => {
    'k': 'a',
    'id': a.browseId,
    't': a.title,
    'ar': [for (final x in a.artists) _ref(x)],
    'y': ?a.year,
    'th': ?a.thumbnail,
  },
  YtArtist a => {
    'k': 'r',
    'id': a.browseId,
    't': a.name,
    'st': ?a.subtitle,
    'th': ?a.thumbnail,
  },
  YtPlaylist p => {
    'k': 'p',
    'id': p.playlistId,
    't': p.title,
    'au': ?p.author,
    'c': ?p.songCount,
    'th': ?p.thumbnail,
  },
};

YtItem? _decodeItem(Object? v) {
  if (v is! Map) return null;
  final title = _str(v['t']);
  final id = _str(v['id']);
  if (title == null || id == null) return null;
  return switch (v['k']) {
    's' => YtSong(
      videoId: id,
      title: title,
      artists: _readRefs(v['ar']),
      album: _readRef(v['al']),
      durationMs: _int(v['d']),
      thumbnail: _str(v['th']),
      explicit: v['e'] == true,
    ),
    'a' => YtAlbum(
      browseId: id,
      title: title,
      artists: _readRefs(v['ar']),
      year: _str(v['y']),
      thumbnail: _str(v['th']),
    ),
    'r' => YtArtist(
      browseId: id,
      name: title,
      subtitle: _str(v['st']),
      thumbnail: _str(v['th']),
    ),
    'p' => YtPlaylist(
      playlistId: id,
      title: title,
      author: _str(v['au']),
      songCount: _int(v['c']),
      thumbnail: _str(v['th']),
    ),
    _ => null,
  };
}

List<YtSong> _songsOf(Object? v) => v is List
    ? [
        for (final e in v)
          if (_decodeItem(e) case final YtSong s) s,
      ]
    : const [];

/// The home feed as a JSON string.
String encodeHomeFeed(YtHomeFeed feed) => jsonEncode({
  'shelves': [
    for (final shelf in feed.shelves)
      {
        't': shelf.title,
        'items': [for (final i in shelf.items) _encodeItem(i)],
      },
  ],
});

/// The home feed from [json], or null when it is not a feed.
YtHomeFeed? decodeHomeFeed(String json) {
  try {
    final v = jsonDecode(json);
    if (v is! Map || v['shelves'] is! List) return null;
    return YtHomeFeed(
      shelves: [
        for (final s in v['shelves'] as List)
          if (s is Map && _str(s['t']) != null)
            YtShelf(
              title: s['t'] as String,
              items: [
                for (final i in (s['items'] as List?) ?? const []) ?_decodeItem(i),
              ],
            ),
      ],
    );
  } catch (_) {
    return null;
  }
}

/// A song list (liked music, history) as a JSON string.
String encodeSongs(List<YtSong> songs) =>
    jsonEncode({'songs': [for (final s in songs) _encodeItem(s)]});

/// A song list from [json], or null when it is not one.
List<YtSong>? decodeSongs(String json) {
  try {
    final v = jsonDecode(json);
    if (v is! Map || v['songs'] is! List) return null;
    return _songsOf(v['songs']);
  } catch (_) {
    return null;
  }
}

/// Library playlists as a JSON string.
String encodePlaylists(List<YtPlaylist> playlists) => jsonEncode({
  'playlists': [for (final p in playlists) _encodeItem(p)],
});

/// Library playlists from [json], or null when it is not a list of them.
List<YtPlaylist>? decodePlaylists(String json) {
  try {
    final v = jsonDecode(json);
    if (v is! Map || v['playlists'] is! List) return null;
    return [
      for (final e in v['playlists'] as List)
        if (_decodeItem(e) case final YtPlaylist p) p,
    ];
  } catch (_) {
    return null;
  }
}

/// The signed-in account as a JSON string.
String encodeAccount(YtAccount account) => jsonEncode({
  'n': ?account.name,
  'h': ?account.handle,
  'a': ?account.avatarUrl,
});

/// The account from [json], or null when it is not one.
YtAccount? decodeAccount(String json) {
  try {
    final v = jsonDecode(json);
    if (v is! Map) return null;
    return YtAccount(
      name: _str(v['n']),
      handle: _str(v['h']),
      avatarUrl: _str(v['a']),
    );
  } catch (_) {
    return null;
  }
}
