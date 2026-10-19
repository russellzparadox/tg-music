/// Last.fm API key pair.
///
/// The built-in pair comes from the build (`--dart-define-from-file`, or the
/// LASTFM_API_KEY / LASTFM_API_SECRET secrets in the GitHub workflow). When it
/// is missing, Settings asks for the user's own key pair instead.
class LastfmKeys {
  const LastfmKeys(this.apiKey, this.apiSecret);

  final String apiKey;
  final String apiSecret;

  bool get isComplete => apiKey.isNotEmpty && apiSecret.isNotEmpty;

  static const String _definedKey = String.fromEnvironment('LASTFM_API_KEY');
  static const String _definedSecret = String.fromEnvironment(
    'LASTFM_API_SECRET',
  );

  static const LastfmKeys builtIn = LastfmKeys(_definedKey, _definedSecret);

  static bool get hasBuiltIn => builtIn.isComplete;

  /// The built-in pair when the build has one, else the user's own pair.
  static LastfmKeys resolve({String? customKey, String? customSecret}) =>
      hasBuiltIn
      ? builtIn
      : LastfmKeys((customKey ?? '').trim(), (customSecret ?? '').trim());
}
