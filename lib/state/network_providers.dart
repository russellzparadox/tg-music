import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/network_status.dart';

final networkStatusProvider = Provider<NetworkStatus>((ref) => NetworkStatus());

/// The phone's connection, from NetworkChannel.kt. Starts as online until the
/// phone says otherwise, and stays online where there is no native side.
class NetworkOnlineNotifier extends Notifier<bool> {
  @override
  bool build() {
    final net = ref.watch(networkStatusProvider);
    var disposed = false;
    StreamSubscription<bool>? sub;
    ref.onDispose(() {
      disposed = true;
      sub?.cancel();
    });
    unawaited(
      net.current().then((online) {
        if (disposed || online == null) return;
        state = online;
        sub = net.changes.listen((v) {
          if (!disposed) state = v;
        });
      }),
    );
    return true;
  }
}

final networkOnlineProvider = NotifierProvider<NetworkOnlineNotifier, bool>(
  NetworkOnlineNotifier.new,
);
