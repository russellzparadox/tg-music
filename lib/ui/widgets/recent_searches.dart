import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/sort_filter_providers.dart';
import '../theme/apple_style.dart';

/// Recent song searches, shown when the search field is empty. Renders
/// nothing until there is at least one remembered search.
class RecentSearches extends ConsumerWidget {
  const RecentSearches({super.key, required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentSearchesProvider).value ?? const <String>[];
    if (recent.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final apple = context.isApple;
    final dao = ref.read(searchHistoryDaoProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  apple ? 'Recent Searches' : 'Recent searches',
                  style: apple
                      ? theme.textTheme.headlineSmall
                      : theme.textTheme.labelLarge,
                ),
              ),
              TextButton(
                onPressed: () async {
                  await dao.clear();
                  ref.invalidate(recentSearchesProvider);
                },
                child: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in recent)
                  InputChip(
                    shape: apple ? null : const StadiumBorder(),
                    label: ConstrainedBox(
                      // Room for the delete icon and padding on a narrow row.
                      constraints: BoxConstraints(
                        maxWidth: (constraints.maxWidth - 72).clamp(48, 600),
                      ),
                      child: Text(
                        q,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    onPressed: () => onPick(q),
                    deleteButtonTooltipMessage: 'Remove $q',
                    onDeleted: () async {
                      await dao.remove(q);
                      ref.invalidate(recentSearchesProvider);
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
