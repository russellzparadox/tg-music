import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/sort_filter_providers.dart';
import '../../state/telegram_connection_providers.dart';
import '../theme/apple_style.dart';
import '../util/format.dart';
import 'chat_filter_sheet.dart';
import 'sheet_dismiss.dart';

/// One 48 dp row for a list scope ('songs' or 'group:' plus the GroupField
/// name): the Favorites / Downloaded filter chips, scrolling horizontally,
/// then the [SortMenuButton]. With [chatFilter] (the Songs tab) the source chat
/// chip is the last chip of the same scrolling row; its chat filter combines
/// (AND) with these chips. Choices persist per scope.
class SortFilterBar extends ConsumerWidget {
  const SortFilterBar({
    super.key,
    required this.scope,
    this.chatFilter = false,
  });

  final String scope;

  /// Adds the [ChatFilterChip] at the end of the chip row.
  final bool chatFilter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(trackListPrefsProvider(scope));
    final notifier = ref.read(trackListPrefsProvider(scope).notifier);
    // Offline, only downloaded songs can play: the filter is on by itself.
    final offline = ref.watch(isOfflineProvider);
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
              child: Row(
                children: [
                  _FilterChip(
                    label: 'Favorites',
                    icon: Icons.favorite_outline,
                    selected: prefs.favoritesOnly,
                    onSelected: (v) =>
                        notifier.set(prefs.copyWith(favoritesOnly: v)),
                  ),
                  const SizedBox(width: 8),
                  if (offline) ...[
                    const OfflineChip(),
                    const SizedBox(width: 8),
                  ],
                  DownloadedOnlyChip(
                    selected: prefs.downloadedOnly || offline,
                    onSelected: offline
                        ? null
                        : (v) =>
                              notifier.set(prefs.copyWith(downloadedOnly: v)),
                  ),
                  if (chatFilter) const ChatFilterChip(),
                ],
              ),
            ),
          ),
          SortMenuButton(scope: scope),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

/// The "Downloaded only" quick filter: lists show only songs that play with no
/// network. [onSelected] is null while offline, when the filter is on by
/// itself.
class DownloadedOnlyChip extends StatelessWidget {
  const DownloadedOnlyChip({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final bool selected;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) => _FilterChip(
    label: 'Downloaded only',
    icon: Icons.download_for_offline_outlined,
    selected: selected,
    onSelected: onSelected,
  );
}

/// Shown while the app has no network: the library is offline.
class OfflineChip extends StatelessWidget {
  const OfflineChip({super.key});

  @override
  Widget build(BuildContext context) {
    return const Chip(
      key: ValueKey('offline-chip'),
      avatar: Icon(Icons.cloud_off_rounded, size: 18),
      label: Text('Offline'),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.apple;
    if (t != null) {
      // Apple style: small rounded rectangles, accent when on.
      return FilterChip(
        side: BorderSide.none,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        backgroundColor: t.fill,
        selectedColor: t.accent,
        avatar: Icon(
          selected ? Icons.check : icon,
          size: 16,
          color: selected ? Colors.white : t.label,
        ),
        label: Text(label),
        labelStyle: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: selected ? Colors.white : t.label),
        selected: selected,
        onSelected: onSelected,
      );
    }
    return FilterChip(
      shape: const StadiumBorder(),
      // No `side` override: the M3 outline gives an unselected chip its
      // boundary (One UI's theme already fills and drops it).
      showCheckmark: false,
      avatar: Icon(selected ? Icons.check : icon, size: 18),
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
    );
  }
}

/// Stadium button showing the current sort key and direction arrow; opens a
/// sheet with the seven keys and an Ascending / Descending control. Group
/// detail screens use only this part.
class SortMenuButton extends ConsumerWidget {
  const SortMenuButton({super.key, required this.scope});

  final String scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(trackListPrefsProvider(scope));
    final label = sortLabel(prefs.sort);
    final direction = prefs.descending ? 'descending' : 'ascending';
    return Tooltip(
      message: 'Sort by $label, $direction',
      child: TextButton.icon(
        style: TextButton.styleFrom(
          shape: const StadiumBorder(),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () => showSortSheet(context, scope),
        icon: Icon(
          prefs.descending
              ? Icons.arrow_downward_rounded
              : Icons.arrow_upward_rounded,
          size: 18,
        ),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

/// The sort sheet for [scope]. Picking another key applies it in its default
/// direction and closes the sheet; tapping the selected key flips direction.
Future<void> showSortSheet(BuildContext context, String scope) {
  return showAppSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(child: _SortSheet(scope: scope)),
  );
}

class _SortSheet extends ConsumerWidget {
  const _SortSheet({required this.scope});

  final String scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(trackListPrefsProvider(scope));
    final notifier = ref.read(trackListPrefsProvider(scope).notifier);
    final theme = Theme.of(context);
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Sort by', style: theme.textTheme.titleMedium),
          ),
          RadioGroup<TrackSort>(
            groupValue: prefs.sort,
            onChanged: (picked) {
              // Toggleable radios report null when the selected one is tapped.
              if (picked == null || picked == prefs.sort) {
                notifier.pickSort(prefs.sort);
                return;
              }
              notifier.pickSort(picked);
              Navigator.of(context).pop();
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final key in uiSortKeys)
                  RadioListTile<TrackSort>(
                    value: key,
                    toggleable: true,
                    title: Text(sortLabel(key)),
                  ),
              ],
            ),
          ),
          const Divider(height: 16),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Ascending')),
                ButtonSegment(value: true, label: Text('Descending')),
              ],
              selected: {prefs.descending},
              onSelectionChanged: (s) =>
                  notifier.set(prefs.copyWith(descending: s.first)),
            ),
          ),
        ],
      ),
    );
  }
}
