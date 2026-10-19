# YouTube Music source (Metrolist-like)

Goal: YouTube Music becomes a third library source next to Telegram and
device music. Every existing feature works on its songs: queue, Playing Next,
shuffle, AutoMix, lyrics, Last.fm, favourites, playlists, widgets, stats,
downloads, both swipe players and every UI style.

This uses YouTube's unofficial InnerTube API, like Metrolist / ViMusic /
InnerTune. It can break when YouTube changes it and is against YouTube's
terms; it is for personal use. Keep the code isolated in `lib/youtube/` so a
breakage never affects Telegram or device playback, and so the feature can be
turned off (Settings > YouTube Music > on/off, default on).

## Data

- `tracks.source = 'youtube'`, id `yt_<videoId>`, chatId 0, messageId 0,
  fileId 0, remoteUniqueId `yt:<videoId>`. Title/artist/album/duration/cover
  URL from InnerTube; cover downloaded into the covers dir like Telegram ones.
- A YouTube song only enters the library when the user adds it (like, add to
  playlist, download, or "Add to library"). Search results and feeds are not
  stored, but play from a transient Track object.
- Downloads: the audio stream (opus/webm or m4a) saved in the app's
  downloads dir and handled by the existing LRU/download system (these files
  are app-owned, so eviction is allowed, unlike device files).

## InnerTube client (lib/youtube/innertube/)

- Base `https://music.youtube.com/youtubei/v1/<endpoint>?prettyPrint=false`,
  POST JSON with a `context.client` block. Endpoints: `search`, `browse`
  (home feed `FEmusic_home`, artist, album, playlist pages), `next` (up next /
  radio: watchEndpoint with `playlistId: RDAMVM<videoId>`), `music/get_search_suggestions`,
  `player` (stream URLs).
- Clients: `WEB_REMIX` for search/browse/next. For `player`, try clients that
  return direct (unciphered) URLs first (ANDROID_VR, IOS), then fall back to
  the `youtube_explode_dart` package's stream manifest for deciphering.
  Prefer audio-only itags: opus 251, then m4a 140.
- Stream URLs expire (~6 h): resolve at play time and re-resolve on a 403,
  like the TDLib stale-file-id handling. Cache the resolved URL with its
  expiry in memory only.
- Parsing lives in small pure functions with fixture-JSON tests (save trimmed
  real response shapes under test/fixtures/youtube/). Every parser tolerates
  missing fields and returns partial results instead of throwing.
- Rate-limit and retry politely; never block the UI; every network error is
  caught and shown as a friendly message.

## Playback

- The player gets a `StreamSource` for youtube tracks: a downloaded file if
  present, else a progressive HTTPS URL (just_audio LockCachingAudioSource so
  a played song is cached and can be analysed by AutoMix afterwards).
- Radio: "Start radio" on any song fills the queue from `next` and keeps
  extending it when the queue nears its end (setting "Autoplay similar songs",
  default on).

## UI (shared layout, all three styles)

- A new "YouTube Music" tab content inside Home (or a source switch at the
  top of Home: Telegram · Device · YouTube), with: search (songs, albums,
  artists, playlists, with suggestions), Quick picks / home feed shelves,
  artist pages (top songs, albums, singles), album and playlist pages using
  the existing detail-screen layout.
- Track actions on a YouTube song: Play next, Add to queue, Start radio, Add
  to library, Add to playlist, Download, Share link.

## Phases

1. Client + search + play + radio + add to library/playlists + download.
2. Home feed, artist / album / playlist pages, search suggestions.
3. Optional sign-in (WebView cookie login to music.youtube.com) to sync
   liked songs, library playlists and history. Store cookies only in the
   app's private storage; never log them.

## Out of scope

Video playback, ads, YouTube comments, uploading.
