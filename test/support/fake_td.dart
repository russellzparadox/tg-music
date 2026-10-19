import 'package:handy_tdlib/api.dart' as td;
import 'package:tg_music/telegram/td_client.dart';

/// A TDLib stand-in for the proxy tests: keeps a proxy list and records every
/// function it is asked to run.
class FakeTd implements TdSender {
  FakeTd({List<td.Proxy>? proxies}) : proxies = proxies ?? [];

  final List<td.Proxy> proxies;
  final List<td.TdFunction> calls = [];
  int _nextId = 100;

  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(fn);
    final res = switch (fn) {
      td.GetProxies() => td.Proxies(proxies: List.of(proxies)),
      td.AddProxy(:final server, :final port, :final enable, :final type) =>
        () {
          final id = _nextId++;
          if (enable) {
            for (var i = 0; i < proxies.length; i++) {
              proxies[i] = _withEnabled(proxies[i], false);
            }
          }
          proxies.add(
            td.Proxy(
              id: id,
              server: server,
              port: port,
              lastUsedDate: 0,
              isEnabled: enable,
              type: type,
            ),
          );
          return td.Ok();
        }(),
      td.EnableProxy(:final proxyId) => () {
        for (var i = 0; i < proxies.length; i++) {
          proxies[i] = _withEnabled(proxies[i], proxies[i].id == proxyId);
        }
        return td.Ok();
      }(),
      td.DisableProxy() => () {
        for (var i = 0; i < proxies.length; i++) {
          proxies[i] = _withEnabled(proxies[i], false);
        }
        return td.Ok();
      }(),
      td.RemoveProxy(:final proxyId) => () {
        proxies.removeWhere((p) => p.id == proxyId);
        return td.Ok();
      }(),
      td.PingProxy() => td.Seconds(seconds: 0.123),
      _ => td.Ok(),
    };
    return res as T;
  }

  static td.Proxy _withEnabled(td.Proxy p, bool enabled) => td.Proxy(
    id: p.id,
    server: p.server,
    port: p.port,
    lastUsedDate: p.lastUsedDate,
    isEnabled: enabled,
    type: p.type,
  );

  /// Functions of type [T], in the order they were sent.
  List<T> callsOf<T extends td.TdFunction>() => calls.whereType<T>().toList();
}
