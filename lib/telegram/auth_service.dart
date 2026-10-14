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

/// Drives TDLib's authorization state machine.
///
/// Listens to updateAuthorizationState on [client.updates]. On
/// authorizationStateWaitTdlibParameters it sends SetTdlibParameters itself
/// using TelegramConfig (emitting AuthMissingApiKeys if not configured),
/// with database/files directories under getApplicationSupportDirectory()/tdlib.
class AuthService {
  AuthService(this.client);
  final TdClient client;

  /// Current state, replayed to new listeners (behaves like a BehaviorSubject).
  Stream<AuthState> get state => throw UnimplementedError();
  AuthState get current => throw UnimplementedError();

  /// Starts listening. Call once after constructing.
  void start() => throw UnimplementedError();

  /// Errors are thrown as TdException with Telegram's message
  /// (e.g. PHONE_NUMBER_INVALID, PHONE_CODE_INVALID, PASSWORD_HASH_INVALID).
  Future<void> submitPhone(String phoneNumber) => throw UnimplementedError();
  Future<void> submitCode(String code) => throw UnimplementedError();
  Future<void> submitPassword(String password) => throw UnimplementedError();
  Future<void> resendCode() => throw UnimplementedError();
  Future<void> logOut() => throw UnimplementedError();
}
