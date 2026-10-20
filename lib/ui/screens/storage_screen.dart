import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/tg_chat.dart';
import '../../state/providers.dart';
import '../../state/storage_providers.dart';
import '../../storage/cache_manager.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/sheet_dismiss.dart';
import '../widgets/oneui_dialog.dart';

const _gb = 1024 * 1024 * 1024;

/// Cache limit choices in bytes; 0 is unlimited.
const _limitChoices = <int>[0, 1 * _gb, 2 * _gb, 5 * _gb, 10 * _gb, 20 * _gb];

String _limitLabel(int bytes) {
  if (bytes == 0) return 'Unlimited';
  if (bytes % _gb == 0) return '${bytes ~/ _gb} GB';
  return formatBytes(bytes);
}

/// Downloaded songs, the cache limit and per-chat cleanup (feature G).
/// Reached from Settings > Storage.
class StorageScreen extends ConsumerStatefulWidget {
  const StorageScreen({super.key});

  @override
  ConsumerState<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends ConsumerState<StorageScreen> {
  bool _busy = false;

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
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
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  static const _keepNote =
      'Songs stay in your library and download again when played. '
      'Copies saved to Music are not touched.';

  Future<void> _clearChat(String chatTitle, int chatId) async {
    final ok = await _confirm(
      title: 'Clear downloads?',
      body: 'Remove downloaded files for $chatTitle? $_keepNote',
      action: 'Clear',
    );
    if (!ok) return;
    await _run(() => ref.read(cacheManagerProvider).clearChat(chatId));
  }

  Future<void> _clearAll() async {
    final ok = await _confirm(
      title: 'Clear all downloads?',
      body: 'Remove downloaded files for all chats? $_keepNote',
      action: 'Clear all',
    );
    if (!ok) return;
    await _run(() => ref.read(cacheManagerProvider).clearAll());
  }

  Future<void> _run(Future<int> Function() action) async {
    setState(() => _busy = true);
    try {
      final freed = await action();
      _snack('Freed ${formatBytes(freed)}');
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickLimit(int current) async {
    final picked = await showAppSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: RadioGroup<int>(
          groupValue: current,
          onChanged: (v) => Navigator.of(ctx).pop<int>(v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Cache limit',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              for (final bytes in _limitChoices)
                RadioListTile<int>(
                  value: bytes,
                  title: Text(_limitLabel(bytes)),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    await ref.read(cacheManagerProvider).setMaxBytes(picked);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final cache = ref.watch(cacheManagerProvider);
    final stats = ref.watch(cacheStatsProvider);
    final tdlib = ref.watch(tdlibCacheBytesProvider);
    final chats = ref.watch(sourceChatsProvider).value ?? const <SourceChat>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Storage')),
      body: stats.when(
        skipLoadingOnReload: true,
        loading: () => const Center(child: ExpressiveLoader()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(friendlyError(e), textAlign: TextAlign.center),
          ),
        ),
        data: (s) => _content(s, tdlib, cache, chats),
      ),
    );
  }

  Widget _content(
    CacheStats s,
    AsyncValue<int?> tdlib,
    CacheManager cache,
    List<SourceChat> chats,
  ) {
    final theme = Theme.of(context);
    final empty = s.trackCount == 0;
    final limit = cache.maxBytes;
    final titles = {for (final c in chats) c.chatId: c.title};
    final chatIds = s.bytesByChat.keys.toList()
      ..sort((a, b) => s.bytesByChat[b]!.compareTo(s.bytesByChat[a]!));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _SummaryCard(stats: s, tdlib: tdlib, limit: limit),
        const SizedBox(height: 16),
        if (empty)
          _EmptyState()
        else ...[
          _group([
            ListTile(
              leading: const Icon(Icons.data_usage_rounded),
              title: const Text('Cache limit'),
              subtitle: Text(_limitLabel(limit)),
              enabled: !_busy,
              onTap: () => _pickLimit(limit),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.favorite_outline_rounded),
              title: const Text('Keep favorites'),
              subtitle: const Text(
                'Least recently played songs are removed first when the limit is reached.',
              ),
              value: cache.keepFavorites,
              onChanged: (v) async {
                await cache.setKeepFavorites(v);
                _refresh();
              },
            ),
          ]),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              'By chat',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          _group([
            for (final id in chatIds)
              ListTile(
                title: Text(titles[id] ?? 'Telegram chat'),
                subtitle: Text(
                  '${songCountLabel(s.countByChat[id] ?? 0)}, '
                  '${formatBytes(s.bytesByChat[id] ?? 0)}',
                ),
                trailing: TextButton(
                  onPressed: _busy
                      ? null
                      : () => _clearChat(titles[id] ?? 'this chat', id),
                  child: const Text('Clear'),
                ),
              ),
          ]),
          const SizedBox(height: 24),
        ],
        if (!empty)
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonal(
              onPressed: _busy || empty ? null : _clearAll,
              child: _busy
                  ? const ExpressiveLoader(size: 24)
                  : const Text('Clear all downloads'),
            ),
          ),
      ],
    );
  }

  /// Connected group of tiles with large outer and small inner corners.
  Widget _group(List<Widget> tiles) {
    final theme = Theme.of(context);
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          Material(
            color: theme.colorScheme.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: groupedRadius(i, tiles.length),
            ),
            child: tiles[i],
          ),
        ],
      ],
    );
  }
}

/// Big total, optional usage bar against the limit, and the other sizes.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.stats,
    required this.tdlib,
    required this.limit,
  });
  final CacheStats stats;
  final AsyncValue<int?> tdlib;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final onColor = scheme.onSecondaryContainer;
    final body = theme.textTheme.bodyMedium?.copyWith(color: onColor);
    final fraction = limit > 0
        ? (stats.totalBytes / limit).clamp(0.0, 1.0).toDouble()
        : null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            formatBytes(stats.totalBytes),
            style: theme.textTheme.displaySmall?.copyWith(color: onColor),
          ),
          Text('Downloaded songs', style: body),
          if (fraction != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox(
                height: 4,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: onColor.withValues(alpha: 0.2)),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fraction,
                      child: ColoredBox(color: onColor),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text('of ${_limitLabel(limit)} limit', style: body),
          ],
          const SizedBox(height: 12),
          Tooltip(
            message:
                'Messages and files Telegram keeps from your chats. You can '
                'clear the downloads of each chat in the list below.',
            triggerMode: TooltipTriggerMode.tap,
            child: Text('Chat cache ${_tdlibLabel(tdlib)}', style: body),
          ),
          Text('Covers ${formatBytes(stats.coversBytes)}', style: body),
        ],
      ),
    );
  }
}

/// "—" while TDLib is still counting, "unavailable" when it could not answer.
String _tdlibLabel(AsyncValue<int?> tdlib) => tdlib.when(
  skipLoadingOnReload: true,
  loading: () => '—',
  error: (e, _) => 'unavailable',
  data: (bytes) => bytes == null ? 'unavailable' : formatBytes(bytes),
);

class _EmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          Icon(Icons.download_for_offline_outlined, size: 48, color: muted),
          const SizedBox(height: 12),
          Text('Nothing downloaded', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Songs you play or download are kept here so they work offline.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
        ],
      ),
    );
  }
}
