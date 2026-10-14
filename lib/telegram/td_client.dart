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
class TdClient {
  TdClient._(this._clientId, this._receivePort);

  final int _clientId;
  // ignore: unused_field
  final ReceivePort _receivePort; // kept alive for the client lifetime
  final _updates = StreamController<td.TdObject>.broadcast();
  final _pending = <int, Completer<td.TdObject>>{};
  int _nextExtra = 1;

  /// All updates from TDLib (anything that is not a reply to [send]).
  Stream<td.TdObject> get updates => _updates.stream;

  static Future<TdClient> start() async {
    await TdPlugin.initialize();
    // Keep TDLib's own logging quiet.
    TdPlugin.instance.tdExecute(
      jsonEncode(const td.SetLogVerbosityLevel(newVerbosityLevel: 1).toJson()),
    );
    final clientId = TdPlugin.instance.tdCreateClientId();
    final port = ReceivePort();
    final client = TdClient._(clientId, port);
    await Isolate.spawn(_receiveLoop, port.sendPort);
    port.listen(client._onMessage);
    // Any request makes TDLib start sending updates for this client id.
    client.send(const td.GetOption(name: 'version')).ignore();
    return client;
  }

  /// Sends [fn] and completes with TDLib's answer. Errors become [TdException].
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final extra = _nextExtra++;
    final c = Completer<td.TdObject>();
    _pending[extra] = c;
    TdPlugin.instance.tdSend(_clientId, jsonEncode(fn.toJson(extra)));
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
