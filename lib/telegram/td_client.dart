import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:handy_tdlib/api.dart' as td;
import 'package:handy_tdlib/client.dart';

/// Thrown when TDLib answers a request with an `error` object.
class TdException implements Exception {
  final int code;
  final String message;
  TdException(this.code, this.message);
  @override
  String toString() => 'TdException($code): $message';
}

/// Thin async wrapper around one TDLib client.
///
/// Requests are sent from the main isolate (td_send is thread-safe and
/// non-blocking). A background isolate loops on td_receive, decodes JSON to
/// TdObjects and posts them back, so the UI never blocks on TDLib.
/// What the Telegram services need from TDLib: a request and its answer.
/// [TdClient] implements it; tests pass a fake.
abstract class TdSender {
  Future<T> send<T extends td.TdObject>(td.TdFunction fn, {Duration timeout});
}

class TdClient implements TdSender {
  TdClient._();

  /// Creates the client without touching TDLib. The native library starts on
  /// the first request (see [_ensureStarted]), so a session that never uses
  /// Telegram never starts TDLib.
  static TdClient create() => TdClient._();

  int? _clientId;
  // ignore: unused_field
  ReceivePort? _receivePort; // kept alive for the client lifetime
  final _updates = StreamController<td.TdObject>.broadcast();
  final _pending = <int, Completer<td.TdObject>>{};
  int _nextExtra = 1;
  Future<void>? _starting;

  /// All updates from TDLib (anything that is not a reply to [send]). Reading
  /// this does not start TDLib.
  Stream<td.TdObject> get updates => _updates.stream;

  /// True once TDLib has been started by a request.
  bool get isStarted => _clientId != null;

  Future<void> _ensureStarted() => _starting ??= _start();

  Future<void> _start() async {
    await TdPlugin.initialize();
    // Keep TDLib's own logging quiet.
    TdPlugin.instance.tdExecute(
      jsonEncode(const td.SetLogVerbosityLevel(newVerbosityLevel: 1).toJson()),
    );
    final clientId = TdPlugin.instance.tdCreateClientId();
    final port = ReceivePort();
    _receivePort = port;
    _clientId = clientId;
    port.listen(_onMessage);
    await Isolate.spawn(_receiveLoop, port.sendPort);
    // Any request makes TDLib start sending updates for this client id.
    send(const td.GetOption(name: 'version')).ignore();
  }

  /// Turns TDLib's network use off or on. Does nothing when TDLib has not been
  /// started, so turning Telegram off never starts it.
  Future<void> setNetworkEnabled(bool enabled) async {
    if (!isStarted) return;
    try {
      await send<td.Ok>(
        td.SetNetworkType(
          type: enabled
              ? const td.NetworkTypeOther()
              : const td.NetworkTypeNone(),
        ),
      );
    } catch (_) {
      // The network state is best effort; the next request retries it.
    }
  }

  /// Sends [fn] and completes with TDLib's answer. Errors become [TdException].
  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    await _ensureStarted();
    final extra = _nextExtra++;
    final c = Completer<td.TdObject>();
    _pending[extra] = c;
    TdPlugin.instance.tdSend(_clientId!, jsonEncode(fn.toJson(extra)));
    try {
      final res = await c.future.timeout(timeout);
      if (res is td.TdError) throw TdException(res.code, res.message);
      return res as T;
    } finally {
      _pending.remove(extra);
    }
  }

  void _onMessage(dynamic msg) {
    if (msg is! td.TdObject) return;
    final extra = msg.extra;
    if (extra is int && _pending.containsKey(extra)) {
      _pending[extra]!.complete(msg);
    } else {
      _updates.add(msg);
    }
  }

  static Future<void> _receiveLoop(SendPort out) async {
    await TdPlugin.initialize();
    while (true) {
      try {
        final raw = TdPlugin.instance.tdReceive(1);
        if (raw == null) {
          // Yield so the isolate stays responsive.
          await Future<void>.delayed(Duration.zero);
          continue;
        }
        try {
          final obj = td.convertJsonToObject(raw);
          if (obj != null) out.send(obj);
        } catch (_) {
          // Unknown/new TDLib object types are skipped.
        }
      } catch (_) {
        // A failing tdReceive must not kill the loop; back off and retry.
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }
}
