import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/sort_filter_providers.dart';
import '../util/format.dart';

/// Favorites / Downloaded chips plus the sort menu for one list scope
/// ('songs' or 'group:' plus the GroupField name). Reads and writes [trackListPrefsProvider].
class SortFilterBar extends ConsumerWidget {
  const SortFilterBar({super.key, required this.scope});

  final String scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(trackListPrefsProvider(scope));
    final notifier = ref.read(trackListPrefsProvider(scope).notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    shape: const StadiumBorder(),
                    side: BorderSide.none,
                    showCheckmark: false,
                    avatar: Icon(
                      prefs.favoritesOnly
                          ? Icons.check
                          : Icons.favorite_outline,
                      size: 18,
                    ),
                    label: const Text('Favorites'),
                    selected: prefs.favoritesOnly,
                    onSelected: (v) =>
                        notifier.set(prefs.copyWith(favoritesOnly: v)),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    shape: const StadiumBorder(),
                    side: BorderSide.none,
                    showCheckmark: false,
                    avatar: Icon(
                      prefs.downloadedOnly
                          ? Icons.check
                          : Icons.download_done_outlined,
                      size: 18,
                    ),
                    label: const Text('Downloaded'),
                    selected: prefs.downloadedOnly,
                    onSelected: (v) =>
                        notifier.set(prefs.copyWith(downloadedOnly: v)),
                  ),
                ],
              ),
            ),
          ),
          SortMenuButton(scope: scope),
        ],
      ),
    );
  }
}

/// Sort-key popup plus the ascending / descending toggle for one scope.
class SortMenuButton extends ConsumerWidget {
  const SortMenuButton({super.key, required this.scope});

  final String scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(trackListPrefsProvider(scope));
    final notifier = ref.read(trackListPrefsProvider(scope).notifier);
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<TrackSort>(
          tooltip: 'Sort by',
          icon: const Icon(Icons.sort),
          initialValue: prefs.sort,
          onSelected: (s) => notifier.set(prefs.copyWith(sort: s)),
          itemBuilder: (_) => [
            for (final s in uiSortKeys)
              CheckedPopupMenuItem<TrackSort>(
                value: s,
                checked: s == prefs.sort,
                child: Text(sortLabel(s)),
              ),
          ],
        ),
        IconButton(
          tooltip: prefs.descending ? 'Descending' : 'Ascending',
          color: scheme.onSurfaceVariant,
          icon: Icon(
            prefs.descending ? Icons.arrow_downward : Icons.arrow_upward,
          ),
          onPressed: () =>
              notifier.set(prefs.copyWith(descending: !prefs.descending)),
        ),
      ],
    );
  }
}
