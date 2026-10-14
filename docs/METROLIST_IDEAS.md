# Metrolist inspiration report (ideas only, GPL-3.0, no code copied)
Repo: github.com/MetrolistGroup/Metrolist (formerly mostafaalagamy/Metrolist; InnerTune/OuterTune lineage). Maintenance mode. Clone: .../scratchpad/metrolist
Paths below are under app/src/main/kotlin/com/metrolist/music/.

## 1. UI patterns
- Player sheet: ui/component/BottomSheet.kt (BottomSheetState with collapsed/expanded bounds, drag-driven progress), ui/player/Player.kt (2182 lines), MiniPlayer.kt. Mini player morphs into the full player by drag progress; art/title cross-interpolate.
- Player background (PlayerBackgroundStyle DEFAULT/GRADIENT/BLUR, constants/PreferenceKeys.kt:427): BLUR = artwork scaled up with heavy blur (100-150dp) behind a scrim (Player.kt ~867); GRADIENT = 3-stop vertical gradient from Palette dominant color -> 60% darker -> black (ui/theme/PlayerColorExtractor.kt). Mini player has the same style option (blur 60dp). Lyrics has its own SOLID/BLUR/GRADIENT.
- Dynamic color from artwork: theme re-seeded from cover (ui/theme/Theme.kt); also 19 preset palettes, Light/Dark/Black(AMOLED)/Dynamic (settings/ThemeScreen.kt, AppearanceSettings.kt). PlayerButtonsStyle DEFAULT/PRIMARY/TERTIARY and slider styles (WavySlider.kt, SquigglySlider.kt) are user-selectable.
- Swipe on artwork (Thumbnail.kt + ThumbnailSnapUtils.kt): pager of prev/current/next art, with a sensitivity setting (SwipeSensitivityKey). Same swipe on mini player.
- Lyrics (ui/component/Lyrics.kt, LyricsLine.kt, LyricsCommon.kt): shown in place of the art in the player (ShowLyricsKey toggle), text size/line spacing, text position (left/center/right), tap-to-seek, per-line animation styles (NONE/FADE/GLOW/SLIDE/KARAOKE/APPLE), interval indicator dots for instrumental gaps, provider priority list drag-reorder (DraggableLyricsProviderList), time offset dialog (ShowOffsetDialog), share lyrics as image card (LyricsImageCard.kt), romanization and translation.
- Queue sheet (ui/player/Queue.kt): a second bottom sheet under the player, collapsed shows "Up next" strip; drag reorder, swipe-to-remove, multi-select with menu (SelectionSongsMenu), lock queue, shuffle/repeat chips, sleep timer and lyrics toggle buttons in the collapsed bar.
- Home (ui/screens/HomeScreen.kt, viewmodels/HomeViewModel.kt): "Speed dial" grid (pinned + keep listening + quick picks mixed), Quick picks (query mixes last played, top of last 7 days, top all-time, ordered by how often referenced), Keep listening, Forgotten favorites (songs whose last-30-days play time < 20% of older play time; DB query forgottenFavorites in db/DatabaseDao.kt:~650), recent history rows, shimmer placeholders (ui/component/shimmer/*), pull to refresh, HideOnScrollFAB for "play random".
- Library (ui/screens/library/LibraryScreen.kt): ChipsRow (ui/component/ChipsRow.kt) with Playlists/Songs/Albums/Artists; inside a tab sub-chips Library/Liked/Downloaded (SongFilter); list/grid toggle (LibraryViewType) + grid size; SortHeader.kt (sort type + ascending/descending toggle + count); in-tab search header (LibrarySearchHeader.kt); DraggableScrollBarOverlay.kt (fast scroll for big lists).
- Sort enums (PreferenceKeys.kt:305+): Songs CREATE_DATE/NAME/ARTIST/PLAY_TIME; Albums +YEAR/SONG_COUNT/LENGTH; Artists +SONG_COUNT; Playlists CREATE_DATE/NAME/SONG_COUNT/LAST_UPDATED; playlist songs add CUSTOM order.
- List item (ui/component/Items.kt): 56dp square art w/ rounded corners, title/subtitle + badges (liked heart, downloaded check, explicit), playing indicator (PlayingIndicator.kt) over art, trailing 3-dot -> bottom sheet menu; optional SwipeToSongBox (swipe = add to queue / play next, SwipeToSongKey).
- Song menu (ui/menu/SongMenu.kt): grid of quick actions on top (Play next / Add to queue / Add to playlist) then list: Edit tags, Share, Download, Go to artist/album, Start radio, Details (ShowMediaInfo.kt).
- Other: Stats screen with period chips (WEEK_1..ALL, constants/StatPeriod.kt), History screen (HistoryScreen.kt) grouped by day, "Wrapped" year-in-review (screens/wrapped/*), EQ wizard (screens/equalizer), Material3SettingsGroup (grouped rounded settings cards).

## 2. Feature gap (relevant to Telegram local audio)
We lack (checked lib/: tables are only tracks, source_chats, playlists, playlist_tracks, lyrics, track_exports; no play events; no speed/skip-silence/crossfade/multi-select):
- Listening history + play counts (Event table: songId, timestamp, playTime) -> unlocks Home sections, Stats, sort-by-plays.
- Home sections: Quick picks, Recently played, Most played, Forgotten favorites, Keep listening.
- Play next / Add to queue actions on every list item + swipe-to-queue (we have track_swipe.dart, verify it covers play next).
- Multi-select with bulk actions (add to playlist, queue, save to phone, delete download).
- Persistent queue (restore queue+position on app restart; huge with our 1,700-song queues).
- Skip silence; tempo/pitch (speed 0.5-2x, pitch); audio normalization (loudness, fits mixed-quality chat uploads); crossfade (+gapless toggle).
- Sort header with direction + more sort keys; list/grid toggle; fast-scroll bar; liked/downloaded sub-filters.
- Lyrics: translation (they use LLM/DeepL; for us: optional on-device or skip), romanization (valuable for Persian/Arabic/Cyrillic titles), time offset per track, tap-to-seek, share-as-image.
- Player backgrounds (blur/gradient), black/AMOLED theme, palette theme from cover.
- Backup/restore of DB+settings (BackupAndRestore.kt), CSV playlist import, search history, Last.fm scrobbling, Android Auto (MediaLibrarySessionCallback), sleep timer extras (stop after current song, fade out, scheduled alarm), auto-download/cache size settings (StorageSettings).
Skip: YouTube login/sync, radio/related, Listen Together, Discord RPC, Cast, recognition, podcasts, AI keys.

## 3. Ranked top 10 for us (Flutter: just_audio, audio_service, riverpod, sqflite)
1. Play history + counts (S-M): add `plays(track_id, ts, listened_ms)` table in library_repository.dart, write on >=30s or 50% listened from audio_handler.dart. Unlocks 2,3,6.
2. Home sections (M): Recently played, Most played (30d), Quick picks, Forgotten favorites (same ratio idea in SQL) as horizontal carousels on a new Home/For you tab; reuse skeletons.
3. Persistent queue (S): serialise queue ids+index+position to sqflite/shared_prefs on change, restore in AudioHandler init (lazy URI resolve since files download on demand).
4. Play next / Add to queue + multi-select bulk bar (M): extend track_actions.dart sheet with quick-action row; long-press enters selection in songs_tab/group detail via a riverpod selection set.
5. Player background blur/gradient from artwork (S): BackdropFilter blur of cover or 3-stop gradient from ColorScheme.fromImageProvider (already dynamic color); toggle in settings; plus Black/AMOLED theme (S).
6. Sort header + filters (S-M): SortHeader widget (key + asc/desc), keys Recently added/Name/Artist/Play count/Duration/Year; chips Liked/Downloaded; persist per tab.
7. Playback tuning (M): just_audio setSkipSilenceEnabled, setSpeed/setPitch sheet in Now Playing, loudness via ReplayGain tag if present or Android LoudnessEnhancer (extend audio_effects.dart). Crossfade is L with just_audio (two players); defer.
8. Stats screen (M): period chips (week/month/all), top songs/artists/chats, total listening time, from plays table; later a "Wrapped" card (L).
9. Lyrics upgrades (M): per-track time offset, tap line to seek, romanization for Persian/Arabic/Cyrillic (transliteration table, S-M), share lyric card (S). Translation optional (L, needs network API).
10. Backup/restore + search history (S-M): export/import sqlite DB (playlists, plays, favorites) via SAF; recent searches chips under the search field; Android Auto browse tree via audio_service MediaBrowser (L, later).
Polish quick wins: fast-scroll thumb for big lists, list/grid toggle for albums/artists, mini-player blur background, stop-after-current + fade-out in sleep timer (S, sleep_timer.dart).
