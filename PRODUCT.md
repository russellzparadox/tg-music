# Product

<!-- impeccable:product-schema 1 -->

> Provenance: written by the design lead from README.md, source, and two device screenshots. No interview was possible in this run (no question tool), so every fact below is inferred from the repository and is marked "(inferred)" where it is not literally stated in README/code. The owner should correct anything wrong.

## Platform

android

## Users
- (inferred) One person: the owner and people like them. They already keep a large music collection inside Telegram chats and channels (a screenshot shows a 1,715-song queue; track metadata includes Persian/Arabic titles, so RTL and mixed-script text is normal).
- Situation: phone in hand or pocket, one-handed, often on mobile data (status bar shows 4.5G), listening for long sessions, sometimes at night (both screenshots are dark theme).
- Job: find a song fast in a very large library, start it, keep it playing, and trust that it will play (downloads on demand from Telegram).

## Product Purpose
TG Music is a Material 3 Expressive music player for audio that lives in the user's Telegram chats. It signs in to Telegram directly via TDLib, imports audio from chats the user picks, downloads what is played, reads file tags (album, genre, cover art), and plays it with lock-screen and notification controls. Success: tap a song and music plays within seconds, the library feels like a normal music app even though the source is chat history, and failures (network, download, Telegram limits) are visible and recoverable instead of silent.

## Positioning
Other players read local files or streaming catalogs. This one treats Telegram chats as the music source: the unusual mechanism is "choose source chats, sync, download on demand". A neighboring player cannot truthfully copy the chat-as-source model (source chats, per-chat sync, on-demand download state).

## Operating Context
- Operate mode. The user is completing tasks: browse, search, queue, play, fix a failing track.
- Android only (no iOS target). Dynamic Color (Material You) from the wallpaper on Android 12+, with a seeded fallback.
- Requires the user's own Telegram api_id/api_hash (dart_defines.json); the app shows a "missing keys" screen otherwise.
- Library is local (SQLite via sqflite); audio files and covers live on device after download.
- Playback runs in a background service (audio_service) with a media notification.

## Capabilities and Constraints
- Screens: splash, missing-keys, error, login (phone, code, 2FA password, confirm-on-another-device), chat picker (first-run onboarding and Settings), Home (Home, Songs, Artists, Albums and Playlists tabs, search on Songs, sync banner, mini player), group detail, playlist detail (Liked songs is a virtual playlist), Now Playing (cover, wavy seek bar, transport, favorite, shuffle, repeat, queue, lyrics, sleep timer, tuning), queue sheet, track actions sheet, listening stats, play history, recycle bin, backup and restore, Settings (appearance, listening, data, Chats, music sources, download all, diagnostics, log out, about).
- Home sections: quick picks, recently played, most played, forgotten favorites, recently added. A new install sees recently added only, until the first play.
- Multi-select works on songs and groups: play, play next, add to queue, add to playlist and save to phone.
- Playback: speed, pitch and skip silence tuning; the queue survives a restart, paused at the saved position.
- Constraints added in 0.4: deleting a song's original message from its Telegram chat is opt-in and cannot be undone; backups hold settings and history, not audio or the Telegram login.
- Known limits (README): archived chats not offered; removing a source keeps files on device; no way back from the code screen after a wrong phone number; email-verification and new-registration accounts cannot sign in.
- Terminology: "songs", "sources" (chats), "queue" ("Up next"), "sync", "download", "favorites" (the heart and the Favorites chip), "Liked songs" (the playlist made from favorites), "history" (play history), "recycle bin" (hidden songs).
- No iOS, no tablet-specific design exists yet (still must not break on wide windows).

## Brand Commitments
- Name: TG Music. Not affiliated with Telegram (About dialog says so); never use Telegram's logo or paper-plane mark as the app's identity.
- The owner explicitly chose Material 3 Expressive and Dynamic Color. Both are binding foundations.
- Cookie/burst polygon shapes (material_new_shapes) already carry the identity: login badge, Now Playing cover, play button, loader.

## Evidence on Hand
- Two real-device screenshots (dark, teal dynamic color): 2FA login and Now Playing.
- docs/EXPRESSIVE_SPEC.md (restyle spec), docs/REVIEW.md.
- No user research, analytics, or testimonials exist; do not invent any.

## Product Principles
1. Playback trust first: the state of the current song (buffering, downloading, failed, retry) is always visible and never silent.
2. Find fast in a huge library: search, sort, and filters are cheap; no chrome that costs vertical space on every screen.
3. Expressive where it is earned, calm where it is read: big shape and color on the player and primary actions; quiet, dense, scannable lists.
4. Native Android first: Material components, system Back and predictive back, edge-to-edge, system font scale, Dynamic Color.
5. Errors speak the user's language: say what happened and the next action (Retry), never a raw TDLib code.

## Accessibility & Inclusion
- Respect system font scale (sp), Remove animations (reduce motion), TalkBack labels on every control, 48 dp touch targets.
- Mixed LTR/RTL content (Persian/Arabic titles): text must align and ellipsize correctly; do not hard-code left alignment for track metadata.
- Dark theme is a first-class scheme (the owner's screenshots are dark).
