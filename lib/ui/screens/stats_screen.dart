import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../data/plays_dao.dart';
import '../../state/providers.dart';
import '../../state/stats_providers.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/cover_art.dart';
import '../widgets/message_view.dart';
import '../widgets/track_actions.dart';
import 'group_detail_screen.dart';
import 'recap_screen.dart';

/// Total listening time for the stats card: "12 h 34 min", "34 min", "45 s",
/// and "0 min" when nothing was played.
String formatListeningTime(int ms) {
  if (ms <= 0) return '0 min';
  final totalSeconds = ms ~/ 1000;
  if (totalSeconds < 60) return totalSeconds == 0 ? '0 min' : '$totalSeconds s';
  final totalMinutes = totalSeconds ~/ 60;
  if (totalMinutes < 60) return '$totalMinutes min';
  return '${totalMinutes ~/ 60} h ${totalMinutes % 60} min';
}

String _playsLabel(int n) => n == 1 ? '1 play' : '$n plays';

const _periodLabels = {
  StatsPeriod.week: 'This week',
  StatsPeriod.month: 'This month',
  StatsPeriod.year: 'This year',
  StatsPeriod.all: 'All time',
};

/// Listening stats: a period picker, a summary card and the top songs,
/// artists and chats of that period.
class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(statsPeriodProvider);
    final summary = ref.watch(statsSummaryProvider);
    final songs = ref.watch(topSongsProvider);
    final artists = ref.watch(topArtistsProvider);
    final chats = ref.watch(topChatsProvider);

    final Widget body;
    final error = [
      summary,
      songs,
      artists,
      chats,
    ].where((a) => a.hasError && !a.hasValue).firstOrNull;
    if (error != null) {
      body = MessageView(
        icon: Icons.error_outline_rounded,
        title: "Couldn't load stats",
        message: friendlyError(error.error!),
        action: TextButton(
          onPressed: () {
            ref.invalidate(statsSummaryProvider);
            ref.invalidate(topSongsProvider);
            ref.invalidate(topArtistsProvider);
            ref.invalidate(topChatsProvider);
          },
          child: const Text('Try again'),
        ),
      );
    } else if (!summary.hasValue ||
        !songs.hasValue ||
        !artists.hasValue ||
        !chats.hasValue) {
      body = const _StatsSkeleton();
    } else if (summary.value!.plays == 0) {
      body = MessageView(
        icon: Icons.insights_outlined,
        title: 'No listening yet',
        message: 'Songs you play for 30 seconds show up here.',
        action: period == StatsPeriod.all
            ? null
            : TextButton(
                onPressed: () =>
                    ref.read(statsPeriodProvider.notifier).set(StatsPeriod.all),
                child: const Text('Show all time'),
              ),
      );
    } else {
      body = _StatsList(
        summary: summary.value!,
        songs: songs.value!,
        artists: artists.value!,
        chats: chats.value!,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Listening stats'),
        actions: [
          IconButton(
            tooltip: 'Yearly recap',
            icon: const Icon(Icons.auto_awesome_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => const RecapScreen(),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            // One row that scrolls sideways on narrow phones, so the four
            // periods read as one group instead of wrapping.
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final p in StatsPeriod.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(_periodLabels[p]!),
                        selected: p == period,
                        shape: const StadiumBorder(),
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onSelected: (_) =>
                            ref.read(statsPeriodProvider.notifier).set(p),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _StatsList extends ConsumerWidget {
  const _StatsList({
    required this.summary,
    required this.songs,
    required this.artists,
    required this.chats,
  });

  final StatsSummary summary;
  final List<TopSong> songs;
  final List<TopArtist> artists;
  final List<TopChat> chats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final onCard = scheme.onSecondaryContainer;

    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Semantics(
        header: true,
        child: Text(text, style: theme.textTheme.titleMedium),
      ),
    );

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(Corners.xl),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatListeningTime(summary.listenedMs),
                  style: theme.textTheme.displaySmall?.copyWith(
                    color: onCard,
                    fontFeatures: tabularFigures,
                  ),
                ),
                Text(
                  'Time listened',
                  style: theme.textTheme.labelLarge?.copyWith(color: onCard),
                ),
                const SizedBox(height: 8),
                Text(
                  '${_playsLabel(summary.plays)} · '
                  '${songCountLabel(summary.distinctSongs)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: onCard.withValues(alpha: 0.8),
                    fontFeatures: tabularFigures,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (songs.isNotEmpty) ...[
          header('Top songs'),
          for (final (i, s) in songs.indexed)
            _RankRow(
              rank: i + 1,
              leading: CoverArt(
                path: s.track.coverPath,
                trackId: s.track.id,
                size: 40,
                radius: Corners.m,
              ),
              title: s.track.title,
              subtitle: s.track.artist,
              trailing: '${s.plays}',
              trailingLabel: _playsLabel(s.plays),
              fraction: s.plays / songs.first.plays,
              onTap: () => ref.read(playerServiceProvider).playQueue([s.track]),
              onLongPress: () => showTrackActions(context, ref, s.track),
            ),
        ],
        if (artists.isNotEmpty) ...[
          header('Top artists'),
          for (final (i, a) in artists.indexed)
            _RankRow(
              rank: i + 1,
              leading: CoverArt(
                path: a.coverPath,
                size: 40,
                radius: Corners.m,
                icon: Icons.person_outline,
              ),
              title: a.artist,
              subtitle: _playsLabel(a.plays),
              trailing: formatListeningTime(a.listenedMs),
              fraction: artists.first.listenedMs <= 0
                  ? (a.plays / artists.first.plays)
                  : a.listenedMs / artists.first.listenedMs,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => GroupDetailScreen(
                    field: GroupField.artist,
                    groupKey: a.artist,
                    label: a.artist,
                  ),
                ),
              ),
            ),
        ],
        if (chats.isNotEmpty) ...[
          header('Top chats'),
          for (final (i, c) in chats.indexed)
            _RankRow(
              rank: i + 1,
              leading: _IconTile(icon: Icons.forum_outlined),
              title: c.title,
              subtitle: _playsLabel(c.plays),
              trailing: formatListeningTime(c.listenedMs),
              fraction: c.plays / chats.first.plays,
            ),
        ],
      ],
    );
  }
}

/// 40 dp tonal square with an icon, matching the cover placeholder.
class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Corners.m),
      ),
      child: Icon(icon, size: 20, color: scheme.onSurfaceVariant),
    );
  }
}

/// One ranked row: rank, cover, title/subtitle, value, and a proportion bar
/// relative to the list's first entry.
class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.rank,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.fraction,
    this.trailingLabel,
    this.onTap,
    this.onLongPress,
  });

  final int rank;
  final Widget leading;
  final String title;
  final String subtitle;
  final String trailing;
  final String? trailingLabel;
  final double fraction;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final f = fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0.0;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Column(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      '$rank',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: muted,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  leading,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Semantics(
                    label: trailingLabel,
                    excludeSemantics: trailingLabel != null,
                    child: Text(
                      trailing,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 84),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: SizedBox(
                  height: 4,
                  child: ColoredBox(
                    color: scheme.surfaceContainerHigh,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FractionallySizedBox(
                        widthFactor: f,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder card and rows while the period's numbers load.
class _StatsSkeleton extends StatelessWidget {
  const _StatsSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.surfaceContainerHigh;
    Widget block(double w, double h, double r) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(r),
      ),
    );
    return ExcludeSemantics(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          block(double.infinity, 128, Corners.xl),
          const SizedBox(height: 24),
          block(120, 16, 8),
          const SizedBox(height: 8),
          for (var i = 0; i < 6; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  const SizedBox(width: 32),
                  block(40, 40, Corners.m),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        block(140 + (i % 3) * 30.0, 14, 7),
                        const SizedBox(height: 8),
                        block(90, 12, 6),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
