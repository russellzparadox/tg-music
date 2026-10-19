import 'package:handy_tdlib/api.dart' as td;

import 'proxy_link.dart';
import 'td_client.dart';

/// A proxy TDLib knows about.
class ProxyEntry {
  const ProxyEntry({
    required this.id,
    required this.spec,
    required this.enabled,
  });

  final int id;
  final ProxySpec spec;
  final bool enabled;
}

/// Proxy settings through TDLib, which keeps the list and the choice itself.
class ProxyService {
  ProxyService(this._td);

  final TdSender _td;

  Future<List<ProxyEntry>> list() async {
    final res = await _td.send<td.Proxies>(const td.GetProxies());
    return [
      for (final p in res.proxies)
        if (_fromTd(p) case final spec?)
          ProxyEntry(id: p.id, spec: spec, enabled: p.isEnabled),
    ];
  }

  /// Adds a proxy; it becomes the one in use when [enable] is true.
  Future<void> add(ProxySpec spec, {bool enable = true}) async {
    await _td.send<td.Ok>(
      td.AddProxy(
        server: spec.server.trim(),
        port: spec.port,
        enable: enable,
        type: _toTd(spec),
      ),
    );
  }

  /// Replaces a saved proxy's address and kind.
  Future<void> edit(int id, ProxySpec spec, {bool enable = false}) async {
    await _td.send<td.Ok>(
      td.EditProxy(
        proxyId: id,
        server: spec.server.trim(),
        port: spec.port,
        enable: enable,
        type: _toTd(spec),
      ),
    );
  }

  Future<void> enable(int id) => _td.send<td.Ok>(td.EnableProxy(proxyId: id));

  /// No proxy: a direct connection.
  Future<void> disable() => _td.send<td.Ok>(const td.DisableProxy());

  Future<void> remove(int id) => _td.send<td.Ok>(td.RemoveProxy(proxyId: id));

  /// Round trip to the proxy in milliseconds.
  Future<int> ping(int id) async {
    final s = await _td.send<td.Seconds>(td.PingProxy(proxyId: id));
    return (s.seconds * 1000).round();
  }

  static td.ProxyType _toTd(ProxySpec spec) => switch (spec.kind) {
    ProxyKind.mtproto => td.ProxyTypeMtproto(secret: spec.secret.trim()),
    ProxyKind.socks5 => td.ProxyTypeSocks5(
      username: spec.username,
      password: spec.password,
    ),
    ProxyKind.http => td.ProxyTypeHttp(
      username: spec.username,
      password: spec.password,
      httpOnly: false,
    ),
  };

  static ProxySpec? _fromTd(td.Proxy p) {
    final t = p.type;
    if (t is td.ProxyTypeMtproto) {
      return ProxySpec(
        kind: ProxyKind.mtproto,
        server: p.server,
        port: p.port,
        secret: t.secret,
      );
    }
    if (t is td.ProxyTypeSocks5) {
      return ProxySpec(
        kind: ProxyKind.socks5,
        server: p.server,
        port: p.port,
        username: t.username,
        password: t.password,
      );
    }
    if (t is td.ProxyTypeHttp) {
      return ProxySpec(
        kind: ProxyKind.http,
        server: p.server,
        port: p.port,
        username: t.username,
        password: t.password,
      );
    }
    return null;
  }
}
