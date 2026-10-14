/// Telegram API credentials.
///
/// Your own keys from https://my.telegram.org (API development tools) take
/// priority when passed at build time:
///   flutter run --dart-define-from-file=dart_defines.json
/// (or the TG_API_ID / TG_API_HASH secrets in the GitHub workflow).
///
/// When none are given, the app falls back to the keys published in the
/// official open-source Telegram Android app (BuildVars.java in DrKLO/Telegram).
/// Telegram's API terms ask each app to use its own keys, so switch to your
/// own once my.telegram.org lets you create them.
class TelegramConfig {
  static const int _fallbackApiId = 4;
  static const String _fallbackApiHash = '014b35b6184100b085b0d0572f9b5103';

  static const int _definedApiId = int.fromEnvironment('TG_API_ID');
  static const String _definedApiHash = String.fromEnvironment('TG_API_HASH');

  static bool get usingOwnKeys => _definedApiId != 0 && _definedApiHash.isNotEmpty;

  static int get apiId => usingOwnKeys ? _definedApiId : _fallbackApiId;
  static String get apiHash => usingOwnKeys ? _definedApiHash : _fallbackApiHash;

  static bool get isConfigured => apiId != 0 && apiHash.isNotEmpty;
}
