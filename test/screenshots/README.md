# Screenshots

Renders every app screen to PNG (fictional data, real fonts) for the UI audit.

Run: `SCREENSHOTS=1 SCREENSHOT_DIR=build/screenshots flutter test --tags screenshots test/screenshots`
Plain `flutter test` (and CI) skips these; output goes to `$SCREENSHOT_DIR` (default `build/screenshots`).
Fonts come from the Flutter SDK cache (`/home/claude/.flutter-sdk/...`); edit the paths in `screenshots_test.dart` if your SDK lives elsewhere.
