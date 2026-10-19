import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

/// Telegram switched on, for tests of the Telegram screens and filters.
/// Harnesses use it through `telegramEnabledProvider.overrideWith(TelegramOn.new)`.
class TelegramOn extends TelegramEnabledNotifier {
  @override
  bool? build() => true;
}

/// Telegram switched off (the default of the local-player mode).
class TelegramOff extends TelegramEnabledNotifier {
  @override
  bool? build() => false;
}

/// Not chosen yet: the Welcome screen is shown.
class TelegramUnset extends TelegramEnabledNotifier {
  @override
  bool? build() => null;
}

/// A Telegram connection that is up and quiet, for harnesses with Telegram on
/// that never run TDLib. Harnesses use it through
/// `telegramConnectionProvider.overrideWith(TelegramConnected.new)`.
class TelegramConnected extends TelegramConnectionNotifier {
  @override
  TgConnection build() => TgConnection.ready;
}
