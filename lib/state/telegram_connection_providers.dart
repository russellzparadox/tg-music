import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:handy_tdlib/api.dart' as td;

import '../telegram/proxy_service.dart';
import '../telegram/td_client.dart';
import 'network_providers.dart';
import 'providers.dart';
import 'sources_providers.dart';

/// Where the Telegram connection is, from TDLib's updateConnectionState.
enum TgConnection {
  /// Nothing reported yet (or Telegram is off).
  unknown,
  waitingForNetwork,
  connectingToProxy,
  connecting,
  updating,
  ready,
}

/// Maps a TDLib connection state to [TgConnection].
TgConnection tgConnectionOf(td.ConnectionState state) => switch (state) {
  td.ConnectionStateWaitingForNetwork() => TgConnection.waitingForNetwork,
  td.ConnectionStateConnectingToProxy() => TgConnection.connectingToProxy,
  td.ConnectionStateConnecting() => TgConnection.connecting,
  td.ConnectionStateUpdating() => TgConnection.updating,
  td.ConnectionStateReady() => TgConnection.ready,
};

/// Follows updateConnectionState while Telegram is on. Reading it never
/// starts TDLib by itself; TDLib sends the updates once it runs.
class TelegramConnectionNotifier extends Notifier<TgConnection> {
  @override
  TgConnection build() {
    if (!ref.watch(telegramOnProvider)) return TgConnection.unknown;
    final sub = ref.read(tdClientProvider).updates.listen((u) {
      if (u is td.UpdateConnectionState) state = tgConnectionOf(u.state);
    });
    ref.onDispose(sub.cancel);
    return TgConnection.unknown;
  }
}

final telegramConnectionProvider =
    NotifierProvider<TelegramConnectionNotifier, TgConnection>(
      TelegramConnectionNotifier.new,
    );

/// True while the app has no network: the phone is offline (NetworkChannel),
/// or Telegram is on and TDLib reports waiting for network. Holds back the
/// Telegram prefetchers, and the not-downloaded playback paths use it too.
final isOfflineProvider = Provider<bool>((ref) {
  if (!ref.watch(networkOnlineProvider)) return true;
  return ref.watch(telegramOnProvider) &&
      ref.watch(telegramConnectionProvider) == TgConnection.waitingForNetwork;
});

/// The request channel to TDLib. Tests override it with a fake.
final tdSenderProvider = Provider<TdSender>(
  (ref) => ref.watch(tdClientProvider),
);

/// Proxy settings through the Telegram client (TDLib keeps the list).
final proxyServiceProvider = Provider<ProxyService>(
  (ref) => ProxyService(ref.watch(tdSenderProvider)),
);
