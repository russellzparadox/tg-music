/// Telegram API credentials. Never hard-code real values here.
///
/// Get your own at https://my.telegram.org (API development tools), then run:
///   flutter run --dart-define=TG_API_ID=12345 --dart-define=TG_API_HASH=abcdef...
/// or put them in a local `dart_defines.json` (git-ignored) and use
///   flutter run --dart-define-from-file=dart_defines.json
class TelegramConfig {
  static const int apiId = int.fromEnvironment('TG_API_ID');
  static const String apiHash = String.fromEnvironment('TG_API_HASH');

  static bool get isConfigured => apiId != 0 && apiHash.isNotEmpty;
}
