import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/telegram_connection_providers.dart';
import '../../telegram/proxy_link.dart';
import '../../telegram/proxy_service.dart';
import '../util/errors.dart';
import '../widgets/apple_list.dart';
import '../widgets/form_field_style.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/oneui_dialog.dart';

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

  Future<void> _confirmRemove(ProxyEntry e) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove this proxy?'),
        content: Text(
          '${proxyKindLabel(e.spec.kind)} · '
          '${e.spec.server}:${e.spec.port} will be removed from your list.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _run(() => ref.read(proxyServiceProvider).remove(e.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(proxyListProvider);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('proxy-add'),
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add proxy'),
      ),
      body: AppleScrollPage(
        title: 'Proxy',
        bottomPadding: 96,
        slivers: [
          list.when(
            loading: () => const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: ExpressiveLoader(size: 40)),
            ),
            error: (e, _) => SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(friendlyError(e), textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton.tonal(
                        key: const ValueKey('proxy-retry'),
                        onPressed: () => ref.invalidate(proxyListProvider),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            data: (entries) {
              final activeId = entries
                  .where((e) => e.enabled)
                  .map((e) => e.id)
                  .firstOrNull;
              return SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: RadioGroup<int?>(
                    groupValue: activeId,
                    onChanged: (v) => _run(() async {
                      if (v == null) {
                        await ref.read(proxyServiceProvider).disable();
                      } else {
                        await ref.read(proxyServiceProvider).enable(v);
                      }
                    }),
                    child: AppleGroup(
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
                                _ => _confirmRemove(e),
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'ping',
                                  child: Text('Test'),
                                ),
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text('Edit'),
                                ),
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
                ),
              );
            },
          ),
        ],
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

/// The field a validation problem belongs to, so its message is shown there.
enum _ProxyField { server, port, secret }

class _ProxyEditorScreenState extends ConsumerState<ProxyEditorScreen> {
  late ProxyKind _kind;
  final _link = TextEditingController();
  final _server = TextEditingController();
  final _port = TextEditingController();
  final _secret = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  // Errors shown under the field they belong to: a bad pasted link, or a
  // field the save check rejected. Only one field error at a time.
  String? _linkError;
  ({_ProxyField field, String message})? _fieldError;
  // A failure from the proxy service itself (not tied to one field).
  String? _saveError;
  bool _busy = false;
  bool _obscureSecret = true;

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
      setState(() => _linkError = null);
      return;
    }
    try {
      final spec = parseProxyLink(text);
      setState(() {
        _fill(spec);
        _linkError = null;
        _fieldError = null;
      });
    } on FormatException catch (e) {
      setState(() => _linkError = e.message);
    }
  }

  /// Clears the error on [field] once the user edits it.
  void _editedField(_ProxyField field) {
    if (_fieldError?.field != field) return;
    setState(() => _fieldError = null);
  }

  String? _errorFor(_ProxyField field) =>
      _fieldError?.field == field ? _fieldError!.message : null;

  /// The fields as typed, or null with the first problem set on its field.
  ProxySpec? _validated() {
    final spec = ProxySpec(
      kind: _kind,
      server: _server.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? 0,
      secret: _secret.text.trim(),
      username: _user.text.trim(),
      password: _pass.text.trim(),
    );
    // Same checks as ProxySpec.validate(), in the same order, but each
    // message says which field it is about.
    final ({_ProxyField field, String message})? problem;
    if (spec.server.isEmpty) {
      problem = (
        field: _ProxyField.server,
        message: 'Enter the server address.',
      );
    } else if (spec.port < 1 || spec.port > 65535) {
      problem = (
        field: _ProxyField.port,
        message: 'The port must be between 1 and 65535.',
      );
    } else if (spec.kind == ProxyKind.mtproto && spec.secret.isEmpty) {
      problem = (
        field: _ProxyField.secret,
        message: 'An MTProto proxy needs its secret.',
      );
    } else {
      problem = null;
    }
    setState(() {
      _fieldError = problem;
      _saveError = null;
    });
    return problem == null ? spec : null;
  }

  Future<void> _save() async {
    final spec = _validated();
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
          _saveError = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mtproto = _kind == ProxyKind.mtproto;
    return AppleScrollPage(
      title: widget.existing == null ? 'Add proxy' : 'Edit proxy',
      actions: [
        TextButton(
          key: const ValueKey('proxy-save'),
          onPressed: _busy ? null : _save,
          child: const Text('Save'),
        ),
      ],
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(16),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (widget.existing == null) ...[
                TextField(
                  key: const ValueKey('proxy-link'),
                  controller: _link,
                  onChanged: _onLink,
                  decoration: formFieldDecoration(
                    context,
                    label: 'Paste a proxy link',
                    hint: 'https://t.me/proxy?server=…',
                    error: _linkError,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              DropdownButtonFormField<ProxyKind>(
                key: const ValueKey('proxy-kind'),
                initialValue: _kind,
                isExpanded: true,
                decoration: formFieldDecoration(context, label: 'Type'),
                items: [
                  for (final k in ProxyKind.values)
                    DropdownMenuItem(value: k, child: Text(proxyKindLabel(k))),
                ],
                onChanged: (k) => setState(() => _kind = k ?? _kind),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proxy-server'),
                controller: _server,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                onChanged: (_) => _editedField(_ProxyField.server),
                decoration: formFieldDecoration(
                  context,
                  label: 'Server',
                  error: _errorFor(_ProxyField.server),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proxy-port'),
                controller: _port,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                // A port is at most five digits; nothing else is allowed.
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(5),
                ],
                onChanged: (_) => _editedField(_ProxyField.port),
                decoration: formFieldDecoration(
                  context,
                  label: 'Port',
                  error: _errorFor(_ProxyField.port),
                ),
              ),
              if (mtproto) ...[
                const SizedBox(height: 12),
                // The secret is a credential: hidden like the password field.
                TextField(
                  key: const ValueKey('proxy-secret'),
                  controller: _secret,
                  obscureText: _obscureSecret,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  onChanged: (_) => _editedField(_ProxyField.secret),
                  decoration: formFieldDecoration(
                    context,
                    label: 'Secret',
                    error: _errorFor(_ProxyField.secret),
                    suffix: IconButton(
                      tooltip: _obscureSecret ? 'Show secret' : 'Hide secret',
                      icon: Icon(
                        _obscureSecret
                            ? Icons.visibility
                            : Icons.visibility_off,
                      ),
                      onPressed: () =>
                          setState(() => _obscureSecret = !_obscureSecret),
                    ),
                  ),
                ),
              ],
              if (!mtproto) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('proxy-user'),
                  controller: _user,
                  textInputAction: TextInputAction.next,
                  decoration: formFieldDecoration(
                    context,
                    label: 'Username (optional)',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('proxy-pass'),
                  controller: _pass,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  decoration: formFieldDecoration(
                    context,
                    label: 'Password (optional)',
                  ),
                ),
              ],
              if (_saveError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _saveError!,
                  key: const ValueKey('proxy-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ]),
          ),
        ),
      ],
    );
  }
}
