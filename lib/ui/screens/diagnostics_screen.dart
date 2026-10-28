import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ads/sponsored.dart' show kAppVersion;
import '../../core/diagnostics.dart';
import '../../state/appearance_providers.dart';
import '../widgets/apple_list.dart';
import '../widgets/oneui_dialog.dart';

/// Recent app events (see [Diagnostics]), newest at the bottom, for sharing
/// when something misbehaves.
class DiagnosticsScreen extends ConsumerStatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  ConsumerState<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends ConsumerState<DiagnosticsScreen> {
  final _scroll = ScrollController();
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = Diagnostics.changes.listen((_) {
      if (!mounted) return;
      // Decide before the new line is laid out: follow the log only when the
      // user is already at (or near) the newest line, so reading older lines
      // is not interrupted.
      final follow = _nearEnd();
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (follow) _scrollToEnd();
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Within about 80 px of the bottom, or not laid out yet.
  bool _nearEnd() {
    if (!_scroll.hasClients) return true;
    final p = _scroll.position;
    return p.maxScrollExtent - p.pixels <= 80;
  }

  void _scrollToEnd() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  Future<void> _confirmClear(int count) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Clear $count ${count == 1 ? 'line' : 'lines'}?'),
        content: const Text(
          'The lines are gone for good. Copy them first if you need to share '
          'them.',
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
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true) Diagnostics.clear();
  }

  Future<void> _copyAll() async {
    final count = Diagnostics.lines.length;
    // A bug report needs to know the build it came from.
    final header =
        'TG Music $kAppVersion · style ${ref.read(appStyleProvider).name} · '
        '${Platform.operatingSystemVersion}';
    await Clipboard.setData(
      ClipboardData(text: '$header\n${Diagnostics.text}'),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Copied $count lines')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = Diagnostics.lines;
    return Scrollbar(
      controller: _scroll,
      child: AppleScrollPage(
        title: 'Diagnostics',
        controller: _scroll,
        bottomPadding: 12,
        actions: [
          // Icon-only so the title keeps its width on a phone; the tooltips
          // carry the labels.
          IconButton(
            tooltip: 'Copy all',
            onPressed: lines.isEmpty ? null : _copyAll,
            icon: const Icon(Icons.copy_all_rounded),
          ),
          IconButton(
            tooltip: 'Clear',
            onPressed: lines.isEmpty ? null : () => _confirmClear(lines.length),
            icon: const Icon(Icons.delete_outline_rounded),
          ),
          const SizedBox(width: 8),
        ],
        slivers: [
          if (lines.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'No events yet',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.all(12),
              sliver: SliverList.builder(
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
        ],
      ),
    );
  }
}
