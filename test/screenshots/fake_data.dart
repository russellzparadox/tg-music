// Fictional library data for the screenshot run. Every artist, album, song,
// playlist and lyric line here is made up.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/youtube/models.dart';

class _AlbumSpec {
  const _AlbumSpec(
    this.artist,
    this.album,
    this.genre,
    this.year,
    this.chatId,
    this.colors,
    this.songs,
  );
  final String artist;
  final String album;
  final String genre;
  final int year;
  final int chatId;
  final (int, int) colors;
  final List<(String, int)> songs; // title, seconds
}

const _albums = <_AlbumSpec>[
  _AlbumSpec('Neon Harbor', 'Glass Tides', 'Indie', 2023, 1001,
      (0xFF6F9CFF, 0xFF1E2A5E), [
    ('Undertow', 214),
    ('Salt & Static', 189),
    ('Lighthouse Hymn', 246),
    ('Blue Hour Radio', 203),
  ]),
  _AlbumSpec('Mira Vale', 'Paper Moons', 'Folk', 2022, 1001,
      (0xFFFFB26B, 0xFF5A2D3C), [
    ('Paper Moons', 198),
    ('Slow Ferris', 232),
    ('Window Seat', 176),
    ('Kettle Light', 211),
  ]),
  _AlbumSpec('The Lantern Club', 'Night Shift Ballads', 'Jazz', 2021, 1001,
      (0xFFFFD27F, 0xFF3B1F4A), [
    ('Last Train to Nowhere', 262),
    ('Velvet Stairwell', 228),
    ('Candle Count', 191),
    ('Morning Tram', 247),
  ]),
  _AlbumSpec('Juniper Moss', 'Wild Thyme', 'Folk', 2024, 1002,
      (0xFF9BE37F, 0xFF1F4A2E), [
    ('Hollow Pines', 205),
    ('Fern Letters', 183),
    ('Thaw', 239),
  ]),
  _AlbumSpec('Kaito Arden', 'Afterglow Sessions', 'Electronic', 2025, 1002,
      (0xFFFF7AB8, 0xFF2B0F3D), [
    ('Dial Tone', 221),
    ('Golden Hour Drift', 257),
    ('Orbit Me', 194),
    ('Quiet Engines', 236),
  ]),
  _AlbumSpec('Solenne', 'Hushed Rooms', 'Ambient', 2020, 1003,
      (0xFF9FD8E8, 0xFF23363F), [
    ('Glass Garden', 301),
    ('Rain on the Tin', 262),
    ('Hush', 178),
  ]),
  _AlbumSpec('Brass & Ash', 'Smokestack Lullabies', 'Rock', 2019, 1003,
      (0xFFE8A96A, 0xFF3A2216), [
    ('Foundry Blues', 243),
    ('Cinder Road', 218),
    ('Iron Lung', 199),
    ('Sunday Furnace', 265),
  ]),
  _AlbumSpec('Velvet Orbit', 'Gravity Lounge', 'Synthpop', 2024, 1003,
      (0xFFB7A6FF, 0xFF141A3A), [
    ('Zero Lounge', 207),
    ('Pulse Garden', 224),
    ('Halo Drive', 249),
    ('Starlit Exit', 188),
  ]),
];

const _chatTitles = {
  1001: 'Indie Finds',
  1002: 'Late Night Lo-Fi',
  1003: 'Road Trip Mix',
};

/// Track model for the seeded library, in list order.
final List<Track> libraryTracks = _buildTracks();

List<Track> _buildTracks() {
  final out = <Track>[];
  var msg = 100;
  for (final a in _albums) {
    final cover = _coverPath(a.album);
    for (var i = 0; i < a.songs.length; i++) {
      final (title, secs) = a.songs[i];
      msg += 1;
      out.add(
        Track(
          id: Track.makeId(a.chatId, msg),
          chatId: a.chatId,
          messageId: msg,
          fileId: msg,
          remoteUniqueId: 'ru_$msg',
          title: title,
          artist: a.artist,
          album: a.album,
          genre: a.genre,
          year: a.year,
          trackNumber: i + 1,
          duration: Duration(seconds: secs),
          fileSize: secs * 16000,
          mimeType: 'audio/mpeg',
          fileName: '${title.replaceAll(' ', '_')}.mp3',
          coverPath: cover,
          dateAdded: DateTime(2026, 10, 1).add(Duration(hours: msg)),
          tagsRead: true,
        ),
      );
    }
  }
  return out;
}

String _coverPath(String album) {
  final slug = album.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  return 'build/screenshot_covers/$slug.png';
}

Track fakeTrack(int index) => libraryTracks[index];

/// Player state with a song playing: the first album's second song, at 1:12.
PlayerSnapshot fakeNowPlaying({required bool playing}) {
  final queue = libraryTracks.sublist(0, 12);
  return PlayerSnapshot(
    queue: queue,
    index: 1,
    playing: playing,
    position: const Duration(seconds: 72),
    duration: queue[1].duration,
    nextTrack: queue[2],
    previousTrack: queue[0],
  );
}

List<TgChat> fakeChats() => const [
  TgChat(id: 1001, title: 'Indie Finds', kind: TgChatKind.channel),
  TgChat(id: 1002, title: 'Late Night Lo-Fi', kind: TgChatKind.supergroup),
  TgChat(id: 1003, title: 'Road Trip Mix', kind: TgChatKind.group),
  TgChat(id: 1004, title: 'Sam (saved music)', kind: TgChatKind.private),
  TgChat(id: 1005, title: 'Study Break Vault', kind: TgChatKind.channel),
];

Lyrics fakeLyrics() => Lyrics(
  source: 'LRCLIB',
  lines: const [
    LyricLine(time: Duration(seconds: 0), text: 'Ferry lights on the water'),
    LyricLine(time: Duration(seconds: 8), text: 'Counting every thing we lost'),
    LyricLine(time: Duration(seconds: 15), text: 'Salt in the air and static'),
    LyricLine(time: Duration(seconds: 22), text: 'Turning the radio low'),
    LyricLine(time: Duration(seconds: 29), text: 'Blue hour rolling in'),
    LyricLine(time: Duration(seconds: 36), text: 'Carry the tide back home'),
    LyricLine(time: Duration(seconds: 44), text: 'Undertow, let it take me'),
    LyricLine(time: Duration(seconds: 51), text: 'Down where the signals fade'),
    LyricLine(time: Duration(seconds: 58), text: 'I will wait on the pier'),
    LyricLine(time: Duration(seconds: 66), text: 'Until the morning comes'),
  ],
);

YtSong _ytSong(String id, String title, String artist, int secs) => YtSong(
  videoId: id,
  title: title,
  artists: [YtRef(name: artist)],
  album: YtRef(name: 'Night Drive Sessions'),
  durationMs: secs * 1000,
);

YtHomeFeed fakeYtHome() => YtHomeFeed(
  shelves: [
    YtShelf(
      title: 'Quick picks',
      items: [
        _ytSong('aaa111', 'Lantern Skyline', 'Pale Harbor', 214),
        _ytSong('aaa112', 'Coastal Echo', 'Miro Ash', 196),
        _ytSong('aaa113', 'Cloud Atlas Waltz', 'The Quiet Set', 238),
        _ytSong('aaa114', 'Midnight Coffee', 'Lena Oak', 181),
      ],
    ),
    YtShelf(
      title: 'Albums for you',
      items: [
        YtAlbum(
          browseId: 'MPREb_one',
          title: 'Dusk Signals',
          artists: [YtRef(name: 'Pale Harbor')],
          year: '2025',
        ),
        YtAlbum(
          browseId: 'MPREb_two',
          title: 'Slow Motion Gardens',
          artists: [YtRef(name: 'Lena Oak')],
          year: '2024',
        ),
      ],
    ),
    YtShelf(
      title: 'Mixed for you',
      items: [
        YtPlaylist(
          playlistId: 'PL_one',
          title: 'Night Drive Mix',
          author: 'YouTube Music',
          songCount: 50,
        ),
      ],
    ),
  ],
);

YtSearchResult fakeYtSearch() => YtSearchResult(
  songs: [
    _ytSong('bbb201', 'Glass Tides', 'Neon Harbor', 214),
    _ytSong('bbb202', 'Glass Garden', 'Solenne', 301),
    _ytSong('bbb203', 'Glass Rain', 'Pale Harbor', 189),
  ],
  albums: const [
    YtAlbum(browseId: 'MPREb_glass', title: 'Glass Tides', artists: [YtRef(name: 'Neon Harbor')], year: '2023'),
  ],
  artists: const [
    YtArtist(browseId: 'UC_neon', name: 'Neon Harbor', subtitle: '1.2M subscribers'),
  ],
  playlists: const [],
);

YtAlbumPage fakeYtAlbumPage() => YtAlbumPage(
  album: const YtAlbum(
    browseId: 'MPREb_glass',
    title: 'Glass Tides',
    artists: [YtRef(name: 'Neon Harbor')],
    year: '2023',
  ),
  songs: [
    _ytSong('ccc301', 'Undertow', 'Neon Harbor', 214),
    _ytSong('ccc302', 'Salt & Static', 'Neon Harbor', 189),
    _ytSong('ccc303', 'Lighthouse Hymn', 'Neon Harbor', 246),
    _ytSong('ccc304', 'Blue Hour Radio', 'Neon Harbor', 203),
  ],
);

YtArtistPage fakeYtArtistPage() => YtArtistPage(
  artist: const YtArtist(
    browseId: 'UC_neon',
    name: 'Neon Harbor',
    subtitle: '1.2M subscribers',
  ),
  shelves: [
    YtShelf(
      title: 'Songs',
      items: [
        _ytSong('ddd401', 'Undertow', 'Neon Harbor', 214),
        _ytSong('ddd402', 'Glass Rain', 'Neon Harbor', 189),
        _ytSong('ddd403', 'Lighthouse Hymn', 'Neon Harbor', 246),
      ],
    ),
    YtShelf(
      title: 'Albums',
      items: [
        const YtAlbum(
          browseId: 'MPREb_glass',
          title: 'Glass Tides',
          artists: [YtRef(name: 'Neon Harbor')],
          year: '2023',
        ),
      ],
    ),
  ],
);

YtPlaylistPage fakeYtPlaylistPage() => YtPlaylistPage(
  playlist: const YtPlaylist(
    playlistId: 'PL_fake',
    title: 'Night Drive Mix',
    author: 'YouTube Music',
    songCount: 4,
  ),
  songs: [
    _ytSong('eee501', 'Dial Tone', 'Kaito Arden', 221),
    _ytSong('eee502', 'Orbit Me', 'Kaito Arden', 194),
    _ytSong('eee503', 'Halo Drive', 'Velvet Orbit', 249),
    _ytSong('eee504', 'Starlit Exit', 'Velvet Orbit', 188),
  ],
);

/// Covers and the seeded database rows. Built once per run.
class FakeLibrary {
  FakeLibrary(this.coversDir);
  final Directory coversDir;

  Future<void> populate(LibraryRepository repo) async {
    for (final entry in _chatTitles.entries) {
      await repo.addSourceChat(entry.key, entry.value);
    }
    await repo.upsertTracks(libraryTracks);
    for (final t in libraryTracks.where((t) => [0, 3, 6, 9, 12, 15, 18, 22, 27].contains(libraryTracks.indexOf(t)))) {
      await repo.setFavorite(t.id, true);
    }
    final now = DateTime.now();
    var n = 0;
    for (final t in libraryTracks) {
      for (var k = 0; k < 1 + (n % 4); k++) {
        await repo.recordPlay(
          PlayEvent(
            trackId: t.id,
            playedAt: now.subtract(Duration(hours: 6 * n + 9 * k)),
            listenedMs: t.duration.inMilliseconds,
            completed: true,
          ),
        );
      }
      n++;
    }
    final dao = PlaylistDao(repo);
    final names = {
      'Morning Coffee': [0, 1, 2, 9, 13],
      'Late Drive': [17, 18, 19, 20, 24],
      'Focus Flow': [22, 23, 25, 26],
      'Weekend Gold': [4, 5, 6, 7, 10],
    };
    for (final entry in names.entries) {
      final pl = await dao.create(entry.key);
      await dao.addTracks(pl.id, [for (final i in entry.value) libraryTracks[i].id]);
    }
  }
}

/// Writes the gradient covers (PNG, generated here) and returns the library.
Future<FakeLibrary> seedLibrary({required Directory coversDir}) async {
  for (final a in _albums) {
    final file = File(_coverPath(a.album));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(_gradientPng(320, 320, a.colors.$1, a.colors.$2, a.album));
  }
  return FakeLibrary(coversDir);
}

/// A square gradient with a soft sun and a horizon line, as an RGB PNG.
Uint8List _gradientPng(int w, int h, int top, int bottom, String seed) {
  int ch(int c, int shift) => (c >> shift) & 0xff;
  final rnd = math.Random(seed.hashCode);
  final cx = w * (0.3 + rnd.nextDouble() * 0.4);
  final cy = h * (0.25 + rnd.nextDouble() * 0.25);
  final r = w * (0.18 + rnd.nextDouble() * 0.12);
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < h; y++) {
    raw.addByte(0);
    final t = y / (h - 1);
    for (var x = 0; x < w; x++) {
      final d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
      final glow = d < r ? 1.0 : math.exp(-(d - r) / (w * 0.12));
      final sx = x / (w - 1);
      final mix = (t * 0.85 + sx * 0.15).clamp(0.0, 1.0);
      final rr = _lerp(ch(top, 16), ch(bottom, 16), mix);
      final gg = _lerp(ch(top, 8), ch(bottom, 8), mix);
      final bb = _lerp(ch(top, 0), ch(bottom, 0), mix);
      raw.addByte(_clamp(rr + (255 - rr) * glow * 0.85));
      raw.addByte(_clamp(gg + (240 - gg) * glow * 0.8));
      raw.addByte(_clamp(bb + (200 - bb) * glow * 0.6));
    }
  }
  final ihdr = BytesBuilder()
    ..add(_u32(w))
    ..add(_u32(h))
    ..addByte(8)
    ..addByte(2)
    ..addByte(0)
    ..addByte(0)
    ..addByte(0);
  final out = BytesBuilder()
    ..add(const [137, 80, 78, 71, 13, 10, 26, 10])
    ..add(_chunk('IHDR', ihdr.toBytes()))
    ..add(_chunk('IDAT', ZLibCodec().encode(raw.toBytes())))
    ..add(_chunk('IEND', const []));
  return out.toBytes();
}

int _lerp(int a, int b, double t) => (a + (b - a) * t).round();
int _clamp(num v) => v.round().clamp(0, 255);

Uint8List _u32(int v) =>
    Uint8List.fromList([(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff]);

Uint8List _chunk(String type, List<int> data) {
  final typeBytes = type.codeUnits;
  final body = [...typeBytes, ...data];
  final out = BytesBuilder()
    ..add(_u32(data.length))
    ..add(body)
    ..add(_u32(_crc32(body)));
  return out.toBytes();
}

final List<int> _crcTable = List.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xff] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}
