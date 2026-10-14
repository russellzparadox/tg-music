import 'dart:async';
import 'dart:io';

import 'package:handy_tdlib/api.dart' as td;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/telegram_config.dart';
import 'td_client.dart';

/// Where the login flow currently is. The UI shows one screen per state.
sealed class AuthState {
  const AuthState();
}

class AuthInitializing extends AuthState {
  const AuthInitializing();
}

class AuthMissingApiKeys extends AuthState {
  const AuthMissingApiKeys();
}

class AuthWaitPhone extends AuthState {
  const AuthWaitPhone();
}

class AuthWaitCode extends AuthState {
  final String phoneNumber;
  final String codeTypeDescription; // e.g. "Telegram app", "SMS"
  const AuthWaitCode(this.phoneNumber, this.codeTypeDescription);
}

class AuthWaitPassword extends AuthState {
  final String hint;
  const AuthWaitPassword(this.hint);
}

/// Shown when Telegram wants to confirm login from another device (QR / link).
class AuthWaitOtherDevice extends AuthState {
  final String link;
  const AuthWaitOtherDevice(this.link);
}

class AuthReady extends AuthState {
  const AuthReady();
}

class AuthLoggingOut extends AuthState {
  const AuthLoggingOut();
}

class AuthClosed extends AuthState {
  const AuthClosed();
}

/// Telegram asked for a login step this app cannot complete (email
/// verification, registration, ...). [message] is shown to the user.
class AuthUnsupported extends AuthState {
  final String message;
  const AuthUnsupported(this.message);
}

/// Drives TDLib's authorization state machine.
///
/// Listens to updateAuthorizationState on [client.updates]. On
/// authorizationStateWaitTdlibParameters it sends SetTdlibParameters itself
/// using TelegramConfig (emitting AuthMissingApiKeys if not configured),
/// with database/files directories under getApplicationSupportDirectory()/tdlib.
class AuthService {
  AuthService(this.client);
  final TdClient client;

  final _replay = _Replay<AuthState>(const AuthInitializing());
  StreamSubscription<td.TdObject>? _sub;
  bool _paramsSent = false;

  /// Current state, replayed to new listeners (behaves like a BehaviorSubject).
  Stream<AuthState> get state => _replay.stream;
  AuthState get current => _replay.value;

  /// Starts listening. Call once after constructing.
  void start() {
    if (_sub != null) return;
    _sub = client.updates.listen((update) {
      if (update is td.UpdateAuthorizationState) {
        _onAuthorizationState(update.authorizationState);
      }
    });
    // TDLib may already have sent its first state before we subscribed, so
    // ask for the current one explicitly.
    client
        .send<td.TdObject>(const td.GetAuthorizationState())
        .then((res) {
          if (res is td.UpdateAuthorizationState) {
            _onAuthorizationState(res.authorizationState);
          } else if (res is td.AuthorizationState) {
            _onAuthorizationState(res);
          }
        })
        .catchError((Object _) {});
  }

  /// Errors are thrown as TdException with Telegram's message
  /// (e.g. PHONE_NUMBER_INVALID, PHONE_CODE_INVALID, PASSWORD_HASH_INVALID).
  Future<void> submitPhone(String phoneNumber) async {
    await client.send<td.Ok>(
      td.SetAuthenticationPhoneNumber(phoneNumber: phoneNumber.trim()),
    );
  }

  Future<void> submitCode(String code) async {
    await client.send<td.Ok>(td.CheckAuthenticationCode(code: code.trim()));
  }

  Future<void> submitPassword(String password) async {
    await client.send<td.Ok>(
      td.CheckAuthenticationPassword(password: password),
    );
  }

  Future<void> resendCode() async {
    await client.send<td.Ok>(const td.ResendAuthenticationCode());
  }

  Future<void> logOut() async {
    await client.send<td.Ok>(const td.LogOut());
  }

  void _onAuthorizationState(td.AuthorizationState s) {
    switch (s) {
      case td.AuthorizationStateWaitTdlibParameters():
        _sendParameters();
      case td.AuthorizationStateWaitPhoneNumber():
        _replay.add(const AuthWaitPhone());
      case td.AuthorizationStateWaitCode(:final codeInfo):
        _replay.add(
          AuthWaitCode(codeInfo.phoneNumber, _describeCodeType(codeInfo.type)),
        );
      case td.AuthorizationStateWaitPassword(:final passwordHint):
        _replay.add(AuthWaitPassword(passwordHint));
      case td.AuthorizationStateWaitOtherDeviceConfirmation(:final link):
        _replay.add(AuthWaitOtherDevice(link));
      case td.AuthorizationStateReady():
        _replay.add(const AuthReady());
      case td.AuthorizationStateLoggingOut():
        _replay.add(const AuthLoggingOut());
      case td.AuthorizationStateClosed():
        _replay.add(const AuthClosed());
      case td.AuthorizationStateWaitEmailAddress() ||
          td.AuthorizationStateWaitEmailCode():
        _replay.add(const AuthUnsupported(
            'Telegram asked for email verification for this account. This app cannot do that yet. Log in with the official Telegram app first, then try again.'));
      case td.AuthorizationStateWaitRegistration():
        _replay.add(const AuthUnsupported(
            'This phone number is not registered on Telegram. Create the account in the official Telegram app first.'));
      case td.AuthorizationStateClosing():
        break;
    }
  }

  void _sendParameters() {
    if (_paramsSent) return;
    if (!TelegramConfig.isConfigured) {
      _replay.add(const AuthMissingApiKeys());
      return;
    }
    _paramsSent = true;
    _replay.add(const AuthInitializing());
    _sendParametersAsync().catchError((Object e) {
      // TDLib will not advance without parameters, so say why instead of
      // leaving the splash screen up forever.
      _paramsSent = false;
      _replay.add(AuthUnsupported(
          'Could not start Telegram: ${e is TdException ? e.message : e}'));
    });
  }

  Future<void> _sendParametersAsync() async {
    final support = await getApplicationSupportDirectory();
    final dbDir = Directory(p.join(support.path, 'tdlib'));
    final filesDir = Directory(p.join(dbDir.path, 'files'));
    await filesDir.create(recursive: true);
    await client.send<td.Ok>(
      td.SetTdlibParameters(
        useTestDc: false,
        databaseDirectory: dbDir.path,
        filesDirectory: filesDir.path,
        databaseEncryptionKey: '',
        useFileDatabase: true,
        useChatInfoDatabase: true,
        useMessageDatabase: true,
        useSecretChats: false,
        apiId: TelegramConfig.apiId,
        apiHash: TelegramConfig.apiHash,
        systemLanguageCode: 'en',
        deviceModel: 'Android',
        systemVersion: 'Android',
        applicationVersion: '1.0.0',
      ),
    );
  }

  static String _describeCodeType(td.AuthenticationCodeType type) =>
      switch (type) {
        td.AuthenticationCodeTypeTelegramMessage() ||
        td.AuthenticationCodeTypeFirebaseAndroid() ||
        td.AuthenticationCodeTypeFirebaseIos() => 'Telegram app',
        td.AuthenticationCodeTypeSms() ||
        td.AuthenticationCodeTypeSmsWord() ||
        td.AuthenticationCodeTypeSmsPhrase() => 'SMS',
        td.AuthenticationCodeTypeCall() ||
        td.AuthenticationCodeTypeFlashCall() ||
        td.AuthenticationCodeTypeMissedCall() => 'phone call',
        td.AuthenticationCodeTypeFragment() => 'Fragment',
      };
}

/// Holds the latest value and replays it to every new listener.
class _Replay<T> {
  _Replay(this._value);

  T _value;
  final _controller = StreamController<T>.broadcast();

  T get value => _value;

  void add(T v) {
    _value = v;
    _controller.add(v);
  }

  Stream<T> get stream {
    late final StreamController<T> out;
    StreamSubscription<T>? sub;
    out = StreamController<T>(
      onListen: () {
        out.add(_value);
        sub = _controller.stream.listen(out.add, onError: out.addError);
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }
}
