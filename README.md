# TG Music

Material You music player for audio from your Telegram chats. It signs in to
Telegram with TDLib, imports audio from the chats you pick, downloads what you
play, and reads the file tags for album, genre and cover art. It keeps a local
listening history, so the Home tab and the stats screen can show what you play.

## Version 0.4

- Five tabs: Home, Songs, Artists, Albums and Playlists. Chats moved to a row
  in Settings.
- Home shows quick picks, recently played, most played, forgotten favorites
  and recently added.
- Listening stats and play history screens. A play counts after 30 seconds or
  half the track, whichever comes first.
- Multi-select on songs and groups, with play, play next, add to queue, add to
  playlist and save to phone.
- Sort and filter bar, recent searches, and a chat filter that works with 100+
  chats.
- Playback tuning (speed, pitch, skip silence, normalize), lyrics timing offset
  and romanization for Arabic and Persian.
- Queue is restored after a restart (paused, at the saved position).
- Backup and restore to a single `.tgmbackup` file (playlists, history,
  favorites and settings; not the Telegram session or audio files).
- Recycle bin: hide songs and restore them later. Deleting the original message
  from the Telegram chat is off by default and needs a warning to turn on.
- Player background (Default, Gradient or Blur), pure black dark theme, and six
  cover shapes.

## Releases

Every push to `main` runs `.github/workflows/build-apk.yml`, which builds one
release APK per ABI named `tg-music-X.Y.N-<abi>.apk` and attaches them to the
GitHub release.

## Build and run

1. Get an API id and hash at <https://my.telegram.org> (API development tools).
2. Copy `dart_defines.example.json` to `dart_defines.json` (git-ignored) and
   fill in `TG_API_ID` and `TG_API_HASH`.
3. Run or build with the defines:

   ```sh
   flutter run --dart-define-from-file=dart_defines.json
   flutter build apk --dart-define-from-file=dart_defines.json
   ```

Without the defines the app opens on a "missing API keys" screen.

## Known limitations

- Archived chats are not offered in the chat picker.
- Removing a source chat removes its tracks from the library, but the
  downloaded files and cover images stay on the device.
- If the phone number is wrong, there is no way back from the code screen;
  wait for the code to expire and start again.
- Telegram accounts that need email verification or a new registration cannot
  sign in yet; the app says so.
