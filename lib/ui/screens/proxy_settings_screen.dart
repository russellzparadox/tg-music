import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/telegram_connection_providers.dart';
import '../../telegram/proxy_link.dart';
import '../../telegram/proxy_service.dart';
import '../util/errors.dart';

/// The saved proxies, the one in use, a ping for each, and add / edit /
/// remove. TDLib keeps the list and the choice.
final proxyListProvider = FutureProvider.autoDispose<List<ProxyEntry>>(
  (ref) => ref.watch(proxyServiceProvider).list(),
);

String proxyKindLabel(ProxyKind k) => switch (k) {
  ProxyKind.mtproto => 'MTProto',
  ProxyKind.socks5 => 'SOCKS5',
  ProxyKind.http => 'HTTP',
};

class ProxySettingsScreen extends ConsumerStatefulWidget {
  const ProxySettingsScreen({super.key});

  @override
  ConsumerState<ProxySettingsScreen> createState() =>
      _ProxySettingsScreenState();
}

class _ProxySettingsScreenState extends ConsumerState<ProxySettingsScreen> {
  final _pings = <int, String>{};

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      _snack(friendlyError(e));
    }
    ref.invalidate(proxyListProvider);
  }

  Future<void> _ping(int id) async {
    setState(() => _pings[id] = 'Testing…');
    try {
      final ms = await ref.read(proxyServiceProvider).ping(id);
      if (mounted) setState(() => _pings[id] = '$ms ms');
    } catch (e) {
      if (mounted) setState(() => _pings[id] = 'Unreachable');
    }
  }

  Future<void> _edit([ProxyEntry? existing]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ProxyEditorScreen(existing: existing),
      ),
    );
    if (saved == true) ref.invalidate(proxyListProvider);
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(proxyListProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Proxy')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('proxy-add'),
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add proxy'),
      ),
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(friendlyError(e), textAlign: TextAlign.center),
          ),
        ),
        data: (entries) {
          final activeId = entries
              .where((e) => e.enabled)
              .map((e) => e.id)
              .firstOrNull;
          return ListView(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
            children: [
              RadioGroup<int?>(
                groupValue: activeId,
                onChanged: (v) => _run(() async {
                  if (v == null) {
                    await ref.read(proxyServiceProvider).disable();
                  } else {
                    await ref.read(proxyServiceProvider).enable(v);
                  }
                }),
                child: Column(
                  children: [
                    const RadioListTile<int?>(
                      key: ValueKey('proxy-none'),
                      value: null,
                      title: Text('No proxy'),
                      subtitle: Text('Connect directly'),
                    ),
                    for (final e in entries)
                      RadioListTile<int?>(
                        key: ValueKey('proxy-${e.id}'),
                        value: e.id,
                        title: Text(
                          '${proxyKindLabel(e.spec.kind)} · '
                          '${e.spec.server}:${e.spec.port}',
                        ),
                        subtitle: Text(_pings[e.id] ?? 'Not tested'),
                        secondary: PopupMenuButton<String>(
                          tooltip: 'Proxy actions',
                          onSelected: (action) => switch (action) {
                            'ping' => _ping(e.id),
                            'edit' => _edit(e),
                            _ => _run(
                              () => ref.read(proxyServiceProvider).remove(e.id),
                            ),
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'ping', child: Text('Test')),
                            PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(
                              value: 'remove',
                              child: Text('Remove'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Add or edit one proxy. A pasted t.me/proxy or tg:// link fills the fields.
class ProxyEditorScreen extends ConsumerStatefulWidget {
  const ProxyEditorScreen({super.key, this.existing});

  final ProxyEntry? existing;

  @override
  ConsumerState<ProxyEditorScreen> createState() => _ProxyEditorScreenState();
}

class _ProxyEditorScreenState extends ConsumerState<ProxyEditorScreen> {
  late ProxyKind _kind;
  final _link = TextEditingController();
  final _server = TextEditingController();
  final _port = TextEditingController();
  final _secret = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _kind = e?.spec.kind ?? ProxyKind.mtproto;
    if (e != null) _fill(e.spec);
  }

  @override
  void dispose() {
    for (final c in [_link, _server, _port, _secret, _user, _pass]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fill(ProxySpec s) {
    _kind = s.kind;
    _server.text = s.server;
    _port.text = '${s.port}';
    _secret.text = s.secret;
    _user.text = s.username;
    _pass.text = s.password;
  }

  void _onLink(String text) {
    if (text.trim().isEmpty) {
      setState(() => _error = null);
      return;
    }
    try {
      final spec = parseProxyLink(text);
      setState(() {
        _fill(spec);
        _error = null;
      });
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  ProxySpec? _spec() {
    final port = int.tryParse(_port.text.trim()) ?? 0;
    final spec = ProxySpec(
      kind: _kind,
      server: _server.text.trim(),
      port: port,
      secret: _secret.text.trim(),
      username: _user.text.trim(),
      password: _pass.text.trim(),
    );
    final problem = spec.validate();
    setState(() => _error = problem);
    return problem == null ? spec : null;
  }

  Future<void> _save() async {
    final spec = _spec();
    if (spec == null) return;
    setState(() => _busy = true);
    try {
      final service = ref.read(proxyServiceProvider);
      final existing = widget.existing;
      if (existing == null) {
        // A new proxy is used at once.
        await service.add(spec);
      } else {
        await service.edit(existing.id, spec, enable: existing.enabled);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mtproto = _kind == ProxyKind.mtproto;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Add proxy' : 'Edit proxy'),
        actions: [
          TextButton(
            key: const ValueKey('proxy-save'),
            onPressed: _busy ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.existing == null) ...[
            TextField(
              key: const ValueKey('proxy-link'),
              controller: _link,
              onChanged: _onLink,
              decoration: const InputDecoration(
                labelText: 'Paste a proxy link',
                hintText: 'https://t.me/proxy?server=…',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
          ],
          DropdownButtonFormField<ProxyKind>(
            key: const ValueKey('proxy-kind'),
            initialValue: _kind,
            decoration: const InputDecoration(
              labelText: 'Type',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final k in ProxyKind.values)
                DropdownMenuItem(value: k, child: Text(proxyKindLabel(k))),
            ],
            onChanged: (k) => setState(() => _kind = k ?? _kind),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('proxy-server'),
            controller: _server,
            decoration: const InputDecoration(
              labelText: 'Server',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('proxy-port'),
            controller: _port,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Port',
              border: OutlineInputBorder(),
            ),
          ),
          if (mtproto) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('proxy-secret'),
              controller: _secret,
              decoration: const InputDecoration(
                labelText: 'Secret',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          if (!mtproto) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('proxy-user'),
              controller: _user,
              decoration: const InputDecoration(
                labelText: 'Username (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('proxy-pass'),
              controller: _pass,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Password (optional)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const ValueKey('proxy-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}
