import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/diagnostics.dart';

/// Recent app events (see [Diagnostics]), newest at the bottom, for sharing
/// when something misbehaves.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  final _scroll = ScrollController();
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = Diagnostics.changes.listen((_) {
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  Future<void> _copyAll() async {
    final count = Diagnostics.lines.length;
    await Clipboard.setData(ClipboardData(text: Diagnostics.text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied $count lines')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = Diagnostics.lines;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Diagnostics'),
        actions: [
          TextButton.icon(
            onPressed: lines.isEmpty ? null : _copyAll,
            icon: const Icon(Icons.copy_all_rounded),
            label: const Text('Copy all'),
          ),
          TextButton.icon(
            onPressed: lines.isEmpty ? null : Diagnostics.clear,
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Clear'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: lines.isEmpty
          ? Center(
              child: Text(
                'No events yet',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          : Scrollbar(
              controller: _scroll,
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                itemCount: lines.length,
                itemBuilder: (context, i) => Text(
                  lines[i],
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.35,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
    );
  }
}
