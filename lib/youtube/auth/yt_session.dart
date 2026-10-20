import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/diagnostics.dart';
import 'yt_auth.dart';

/// Where the sign-in cookie string is kept: SharedPreferences, under a key the
/// backup service never reads or writes (see BackupService._skipPref).
const ytCookieKey = 'yt_auth_cookie';

/// The signed-in account as shown in Settings. Names and avatars are data
/// from YouTube; nothing else about the account is stored.
class YtAccount {
  const YtAccount({this.name, this.handle, this.avatarUrl});

  final String? name;
  final String? handle;
  final String? avatarUrl;

  /// What to show as the account's name.
  String get displayName => (name?.isNotEmpty ?? false)
      ? name!
      : ((handle?.isNotEmpty ?? false) ? handle! : 'YouTube Music account');

  @override
  bool operator ==(Object other) =>
      other is YtAccount &&
      other.name == name &&
      other.handle == handle &&
      other.avatarUrl == avatarUrl;

  @override
  int get hashCode => Object.hash(name, handle, avatarUrl);
}

enum YtAuthStatus {
  /// No sign-in cookie is stored.
  signedOut,

  /// A sign-in cookie is stored and the server has accepted it (or not tried).
  signedIn,

  /// The server refused the stored cookie. Shows "Sign in again".
  expired,
}

class YtAuthSnapshot {
  const YtAuthSnapshot({this.status = YtAuthStatus.signedOut, this.account});

  final YtAuthStatus status;
  final YtAccount? account;

  bool get isSignedIn => status == YtAuthStatus.signedIn;
}

/// The stored sign-in cookie. Tests use a fake; the app uses [PrefsCookieStore].
abstract interface class YtCookieStore {
  Future<String?> read();
  Future<void> write(String cookie);
  Future<void> delete();
}

/// Stores nothing: always signed out. The default session (see
/// ytSessionProvider).
class NullCookieStore implements YtCookieStore {
  const NullCookieStore();

  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String cookie) async {}

  @override
  Future<void> delete() async {}
}

class PrefsCookieStore implements YtCookieStore {
  PrefsCookieStore(this._prefs);

  final SharedPreferences _prefs;

  @override
  Future<String?> read() async {
    try {
      final value = _prefs.getString(ytCookieKey);
      return (value == null || value.isEmpty) ? null : value;
    } catch (e) {
      Diagnostics.log('yt', 'sign-in: could not read the stored session ($e)');
      return null;
    }
  }

  @override
  Future<void> write(String cookie) => _prefs.setString(ytCookieKey, cookie);

  @override
  Future<void> delete() => _prefs.remove(ytCookieKey);
}

/// Reads and clears the WebView's cookies (Kotlin CookieChannel).
abstract interface class YtWebCookies {
  /// The cookie string for [url], or '' when none could be read.
  Future<String> cookiesFor(String url);

  /// Removes every cookie of the sign-in WebView.
  Future<void> clear();
}

/// The YouTube Music sign-in: the stored cookie, its state and the account.
/// Never logs cookie values or headers.
/// Longest a stored-session read or delete may take.
const _storeTimeout = Duration(seconds: 5);

class YtSession implements YtAuthSource {
  YtSession({required this.store, this.webCookies});

  final YtCookieStore store;
  final YtWebCookies? webCookies;

  final _changes = StreamController<void>.broadcast();
  YtCredentials? _credentials;
  YtAuthStatus _status = YtAuthStatus.signedOut;
  YtAccount? _account;

  /// Fires after the state or the account changes.
  Stream<void> get changes => _changes.stream;

  YtAuthSnapshot get snapshot =>
      YtAuthSnapshot(status: _status, account: _account);

  YtAuthStatus get status => _status;

  bool get isSignedIn => _status == YtAuthStatus.signedIn;

  @override
  YtCredentials? get credentials =>
      _status == YtAuthStatus.signedIn ? _credentials : null;

  /// Reads the stored cookie at start-up. A stored cookie starts as signed in;
  /// the first refused request turns it into expired.
  Future<void> load() async {
    // A read that fails or never answers means signed out, never a block.
    String? stored;
    try {
      stored = await store.read().timeout(_storeTimeout);
    } catch (e) {
      Diagnostics.log('yt', 'sign-in: could not read the stored session (${e.runtimeType})');
    }
    final creds = stored == null ? null : YtCredentials.fromCookie(stored);
    _credentials = creds;
    _status = creds == null ? YtAuthStatus.signedOut : YtAuthStatus.signedIn;
    _notify();
  }

  /// Saves the cookie string read after a successful WebView sign-in. False
  /// (and nothing saved) when the string has no sign-in cookie.
  Future<bool> saveCookie(String cookie) async {
    final creds = YtCredentials.fromCookie(cookie);
    if (creds == null) {
      Diagnostics.log('yt', 'sign-in: no sign-in cookie yet');
      return false;
    }
    await store.write(cookie);
    _credentials = creds;
    _status = YtAuthStatus.signedIn;
    Diagnostics.log('yt', 'sign-in: session saved');
    _notify();
    return true;
  }

  /// Forgets the session: the stored cookie, the WebView cookies and the
  /// account. The WebView step is best effort; the stored cookie is always
  /// removed.
  Future<void> signOut() async {
    try {
      await store.delete().timeout(_storeTimeout);
    } catch (e) {
      Diagnostics.log('yt', 'sign-out: stored session not removed (${e.runtimeType})');
    }
    _credentials = null;
    _status = YtAuthStatus.signedOut;
    _account = null;
    _notify();
    try {
      await webCookies?.clear();
    } catch (e) {
      Diagnostics.log('yt', 'sign-out: could not clear WebView cookies ($e)');
    }
    Diagnostics.log('yt', 'sign-out: session cleared');
  }

  @override
  void onRejected(int statusCode) {
    if (_status != YtAuthStatus.signedIn) return;
    _status = YtAuthStatus.expired;
    Diagnostics.log(
      'yt',
      'session expired: the server refused the sign-in (HTTP $statusCode)',
    );
    _notify();
  }

  /// Records the account read from `account/account_menu` (or the cache).
  void setAccount(YtAccount? account) {
    if (account == _account) return;
    _account = account;
    _notify();
  }

  /// The WebView's cookie string for YouTube Music, or '' when unavailable.
  Future<String> readWebCookies() async {
    try {
      return (await webCookies?.cookiesFor(ytOrigin)) ?? '';
    } catch (e) {
      Diagnostics.log('yt', 'sign-in: WebView cookies not read (${e.runtimeType})');
      return '';
    }
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}
