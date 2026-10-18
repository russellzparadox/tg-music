import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../util/format.dart';

/// Thin progress strip shown under the search bar while a chat is syncing.
class SyncBanner extends ConsumerWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(syncProgressProvider, (prev, next) {
      final p = next.value;
      if (p != null && p.done && p.error != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Sync failed: ${p.error}')));
      }
    });
    final progress = ref.watch(activeSyncProvider);
    if (progress == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Apple style: a thinner accent bar.
          LinearProgressIndicator(
            minHeight: context.isApple ? 3 : 6,
            borderRadius: BorderRadius.all(
              Radius.circular(context.isApple ? 1.5 : 3),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Syncing Telegram · found ${progress.found}, added ${progress.added}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}
