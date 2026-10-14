# TG Music

Material You music player for audio from your Telegram chats. It signs in to
Telegram with TDLib, imports audio from the chats you pick, downloads what you
play, and reads the file tags for album, genre and cover art.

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
