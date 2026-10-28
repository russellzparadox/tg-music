import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/plays_dao.dart';
import '../../state/providers.dart';
import '../../state/stats_providers.dart';
import '../../state/ui_providers.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/list_skeleton.dart';
import '../widgets/message_view.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';
import '../widgets/oneui_dialog.dart';

const _pageSize = 100;

/// Load the next page when the user is this close to the end of the list.
const _loadMoreExtent = 600.0;

String _two(int n) => n.toString().padLeft(2, '0');

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Day header for [day] relative to [today]: "Today", "Yesterday",
/// "Mon, Oct 12" within the current year, "Mon, Oct 12, 2025" otherwise.
String historyDayLabel(DateTime day, DateTime today) {
  final d = DateTime(day.year, day.month, day.day);
  final t = DateTime(today.year, today.month, today.day);
  if (d == t) return 'Today';
  if (d == DateTime(t.year, t.month, t.day - 1)) return 'Yesterday';
  final base = '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';
  return d.year == t.year ? base : '$base, ${d.year}';
}

/// Every play, newest first, grouped by day. Rows play the song, swipe to
/// remove one play; the overflow menu clears everything.
///
/// The screen keeps its own list (not [historyProvider]) because it pages and
/// because a dismissed row must leave the list synchronously.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _scroll = ScrollController();
  List<HistoryEntry>? _entries;
  Object? _error;
  bool _hasMore = true;
  bool _loadingMore = false;

  /// Bumped by each reload so a slow, stale answer is dropped.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Reloads everything currently shown (at least one page), e.g. after a new
  /// play was recorded or a row was deleted.
  Future<void> _reload() async {
    final gen = ++_generation;
    final limit = (_entries?.length ?? 0) > _pageSize
        ? _entries!.length
        : _pageSize;
    try {
      final rows = await ref.read(playsDaoProvider).history(limit: limit);
      if (!mounted || gen != _generation) return;
      setState(() {
        _entries = rows;
        _error = null;
        _hasMore = rows.length == limit;
        _loadingMore = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() => _error = e);
    }
  }

  void _maybeLoadMore() {
    final entries = _entries;
    if (!mounted ||
        entries == null ||
        entries.isEmpty ||
        !_hasMore ||
        _loadingMore ||
        !_scroll.hasClients) {
      return;
    }
    if (_scroll.position.extentAfter > _loadMoreExtent) return;
    _loadMore(entries.last.playId);
  }

  Future<void> _loadMore(int beforePlayId) async {
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final rows = await ref
          .read(playsDaoProvider)
          .history(limit: _pageSize, beforePlayId: beforePlayId);
      if (!mounted || gen != _generation) return;
      setState(() {
        _entries = [...?_entries, ...rows];
        _hasMore = rows.length == _pageSize;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _hasMore = false;
        _loadingMore = false;
      });
      _snack(friendlyError(e));
    }
  }

  void _snack(String text) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Hides the play at once; the delete is final only when the snackbar
  /// closes without "Undo", which puts the row back where it was.
  Future<void> _delete(HistoryEntry entry) async {
    final before = _entries ?? const <HistoryEntry>[];
    final index = before.indexWhere((e) => e.playId == entry.playId);
    setState(
      () => _entries = [
        for (final e in before)
          if (e.playId != entry.playId) e,
      ],
    );
    var undone = false;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      await _commitDelete(entry);
      return;
    }
    messenger.hideCurrentSnackBar();
    final bar = messenger.showSnackBar(
      SnackBar(
        content: const Text('Removed from history'),
        // The delete is committed only when this closes, so it must close on
        // its own: a snackbar with an action can otherwise persist.
        persist: false,
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            undone = true;
            if (!mounted) return;
            setState(() {
              final list = [...(_entries ?? const <HistoryEntry>[])];
              list.insert(index < 0 ? 0 : index.clamp(0, list.length), entry);
              _entries = list;
            });
          },
        ),
      ),
    );
    await bar.closed;
    if (!undone) await _commitDelete(entry);
  }

  Future<void> _commitDelete(HistoryEntry entry) async {
    try {
      await ref.read(playsDaoProvider).deletePlay(entry.playId);
    } catch (e) {
      if (mounted) _snack(friendlyError(e));
      _reload();
    }
  }

  Future<void> _confirmClear() async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear play history?'),
        content: const Text(
          'Listening stats and play counts start over. This cannot be undone.',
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
    if (ok != true || !mounted) return;
    try {
      await ref.read(playsDaoProvider).clearHistory();
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _hasMore = false;
      });
      _snack('History cleared');
    } catch (e) {
      if (mounted) _snack(friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(libraryVersionProvider, (_, _) => _reload());
    ref.listen(favoriteVersionProvider, (_, _) => _reload());
    final entries = _entries;

    final Widget body;
    if (entries == null && _error != null) {
      body = MessageView(
        icon: Icons.error_outline_rounded,
        title: "Couldn't load history",
        message: friendlyError(_error!),
        action: TextButton(onPressed: _reload, child: const Text('Try again')),
      );
    } else if (entries == null) {
      body = const ListSkeleton();
    } else if (entries.isEmpty) {
      body = MessageView(
        icon: Icons.history_rounded,
        title: 'No history yet',
        message: 'Songs you listen to appear here.',
        action: TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('Back to music'),
        ),
      );
    } else {
      body = _HistoryList(
        entries: entries,
        controller: _scroll,
        loadingMore: _loadingMore,
        onDelete: _delete,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Play history'),
        actions: [
          if (entries != null && entries.isNotEmpty)
            PopupMenuButton<void>(
              tooltip: 'More options',
              itemBuilder: (_) => [
                PopupMenuItem<void>(
                  onTap: _confirmClear,
                  child: const Text('Clear history'),
                ),
              ],
            ),
        ],
      ),
      body: body,
    );
  }
}

/// Flat list of day headers and play rows.
class _HistoryList extends ConsumerWidget {
  const _HistoryList({
    required this.entries,
    required this.controller,
    required this.loadingMore,
    required this.onDelete,
  });

  final List<HistoryEntry> entries;
  final ScrollController controller;
  final bool loadingMore;
  final ValueChanged<HistoryEntry> onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = ref.watch(currentTrackIdProvider);
    final today = DateTime.now();

    // Group by day (not just by consecutive rows), so each day gets exactly
    // one header even when the entries are not in day order.
    final byDay = <String, List<HistoryEntry>>{};
    for (final e in entries) {
      byDay.putIfAbsent(historyDayLabel(e.playedAt, today), () => []).add(e);
    }
    final items = <Object>[
      for (final day in byDay.entries) ...[day.key, ...day.value],
    ];

    return ListView.builder(
      controller: controller,
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: items.length + (loadingMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == items.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: ExpressiveLoader(size: 32)),
          );
        }
        final item = items[i];
        if (item is String) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Semantics(
              header: true,
              child: Text(
                item,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFeatures: tabularFigures,
                ),
              ),
            ),
          );
        }
        final entry = item as HistoryEntry;
        final track = entry.track;
        final time =
            '${_two(entry.playedAt.hour)}:${_two(entry.playedAt.minute)}';
        return Dismissible(
          key: ValueKey('play-${entry.playId}'),
          direction: DismissDirection.endToStart,
          background: Container(
            margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            padding: const EdgeInsetsDirectional.only(end: 24),
            alignment: AlignmentDirectional.centerEnd,
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(
              Icons.delete_outline,
              color: scheme.onErrorContainer,
              semanticLabel: 'Remove from history',
            ),
          ),
          onDismissed: (_) => onDelete(entry),
          child: TrackTile(
            track: track,
            isCurrent: track.id == current,
            onTap: () => ref.read(playerServiceProvider).playQueue([track]),
            onLongPress: () => showTrackActions(context, ref, track),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  time,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: tabularFigures,
                  ),
                ),
                IconButton(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert),
                  onPressed: () => showTrackActions(context, ref, track),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
