import 'package:flutter/material.dart';

import '../../../data/recap_dao.dart';
import '../../theme/expressive_shapes.dart';
import '../../util/format.dart';
import '../cover_art.dart';
import 'count_up.dart';
import 'recap_collage.dart';
import 'recap_helpers.dart';

/// Foreground and background pair for one story page. Built from the theme's
/// container colours, so light and dark both keep the text readable.
class RecapTone {
  const RecapTone({required this.background, required this.foreground});

  final Color background;
  final Color foreground;

  Color get muted => foreground.withValues(alpha: 0.75);
}

/// Page [index] of a story takes the next tone, cycling through four.
RecapTone recapToneFor(ColorScheme s, int index) {
  final tones = [
    RecapTone(background: s.primaryContainer, foreground: s.onPrimaryContainer),
    RecapTone(
      background: s.tertiaryContainer,
      foreground: s.onTertiaryContainer,
    ),
    RecapTone(
      background: s.secondaryContainer,
      foreground: s.onSecondaryContainer,
    ),
    RecapTone(background: s.surfaceContainerHigh, foreground: s.onSurface),
  ];
  return tones[index % tones.length];
}

/// One story page. Paints its own gradient so the page reads the same in
/// light and dark. [onShare] is only used by the summary page.
class RecapStoryPage extends StatelessWidget {
  const RecapStoryPage({
    super.key,
    required this.page,
    required this.recap,
    required this.tone,
    this.topInset = 0,
    this.onShare,
    this.sharing = false,
  });

  final RecapPage page;
  final Recap recap;
  final RecapTone tone;

  /// Space kept free above the content for the story header.
  final double topInset;
  final VoidCallback? onShare;
  final bool sharing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = tone.foreground;
    final label = theme.textTheme.titleMedium?.copyWith(color: tone.muted);
    final headline = theme.textTheme.headlineMedium?.copyWith(color: fg);
    final display = theme.textTheme.displayLarge?.copyWith(
      color: fg,
      fontFeatures: tabularFigures,
    );
    final body = theme.textTheme.titleMedium?.copyWith(color: fg);

    final content = switch (page) {
      RecapPage.intro => _Intro(
        recap: recap,
        display: display,
        label: label,
        body: body,
      ),
      RecapPage.topSongs => _RankList(
        title: 'Top songs',
        headline: headline,
        rows: [
          for (final (i, s) in recap.topSongs.indexed)
            RecapRankRow(
              rank: i + 1,
              tone: tone,
              leading: CoverArt(
                path: s.track.coverPath,
                size: 52,
                radius: Corners.m,
              ),
              title: s.track.title,
              subtitle: s.track.artist,
              trailing: recapPlaysLabel(s.plays),
            ),
        ],
      ),
      RecapPage.topArtists => _RankList(
        title: 'Top artists',
        headline: headline,
        rows: [
          for (final (i, a) in recap.topArtists.indexed)
            RecapRankRow(
              rank: i + 1,
              tone: tone,
              leading: CoverArt(
                path: a.coverPath,
                size: 52,
                radius: Corners.m,
                icon: Icons.person_outline,
              ),
              title: a.name,
              subtitle: recapPlaysLabel(a.plays),
              trailing: recapMinutesText(a.listenedMs ~/ 60000),
            ),
        ],
      ),
      RecapPage.topAlbums => _RankList(
        title: 'Top albums',
        headline: headline,
        rows: [
          for (final (i, a) in recap.topAlbums.indexed)
            RecapRankRow(
              rank: i + 1,
              tone: tone,
              leading: CoverArt(
                path: a.coverPath,
                size: 52,
                radius: Corners.m,
                icon: Icons.album_outlined,
              ),
              title: a.name,
              subtitle: recapPlaysLabel(a.plays),
              trailing: recapMinutesText(a.listenedMs ~/ 60000),
            ),
        ],
      ),
      RecapPage.topGenres => _RankList(
        title: 'Top genres',
        headline: headline,
        rows: [
          for (final (i, g) in recap.topGenres.indexed)
            RecapRankRow(
              rank: i + 1,
              tone: tone,
              leading: CoverArt(
                path: g.coverPath,
                size: 52,
                radius: Corners.m,
                icon: Icons.label_outline,
              ),
              title: g.name,
              subtitle: recapPlaysLabel(g.plays),
              trailing: recapMinutesText(g.listenedMs ~/ 60000),
            ),
        ],
      ),
      RecapPage.topMonth => _TopMonth(
        recap: recap,
        display: display,
        label: label,
        body: body,
      ),
      RecapPage.streak => _Streak(
        recap: recap,
        display: display,
        label: label,
        body: body,
      ),
      RecapPage.firstSong => _FirstSong(
        recap: recap,
        headline: headline,
        label: label,
        body: body,
      ),
      RecapPage.newArtists => _NewArtists(
        recap: recap,
        display: display,
        label: label,
      ),
      RecapPage.summary => _Summary(
        recap: recap,
        tone: tone,
        headline: headline,
        body: body,
        onShare: onShare,
        sharing: sharing,
      ),
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [tone.background, theme.colorScheme.surface],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, topInset + 16, 24, 32),
        child: SingleChildScrollView(child: content),
      ),
    );
  }
}

/// A numbered row for the top lists: rank, leading cover, two lines, value.
class RecapRankRow extends StatelessWidget {
  const RecapRankRow({
    super.key,
    required this.rank,
    required this.tone,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final int rank;
  final RecapTone tone;
  final Widget leading;
  final String title;
  final String subtitle;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '$rank',
              style: theme.textTheme.titleMedium?.copyWith(
                color: tone.muted,
                fontFeatures: tabularFigures,
              ),
            ),
          ),
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: tone.foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tone.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            trailing,
            style: theme.textTheme.labelLarge?.copyWith(
              color: tone.foreground,
              fontFeatures: tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({
    required this.recap,
    required this.display,
    required this.label,
    required this.body,
  });

  final Recap recap;
  final TextStyle? display;
  final TextStyle? label;
  final TextStyle? body;

  @override
  Widget build(BuildContext context) {
    final minutes = recap.listenedMinutes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your music recap', style: label),
        Text(recapPeriodTitle(recap.period), style: body),
        const SizedBox(height: 48),
        CountUp(value: minutes, style: display, format: (n) => '$n'),
        Text('minutes listened', style: label),
        const SizedBox(height: 24),
        Text(
          '${recapPlaysLabel(recap.plays)} · '
          '${recapSongsLabel(recap.distinctSongs)}',
          style: body,
        ),
      ],
    );
  }
}

class _RankList extends StatelessWidget {
  const _RankList({
    required this.title,
    required this.headline,
    required this.rows,
  });

  final String title;
  final TextStyle? headline;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(title, style: headline)),
        const SizedBox(height: 16),
        ...rows,
      ],
    );
  }
}

class _TopMonth extends StatelessWidget {
  const _TopMonth({
    required this.recap,
    required this.display,
    required this.label,
    required this.body,
  });

  final Recap recap;
  final TextStyle? display;
  final TextStyle? label;
  final TextStyle? body;

  @override
  Widget build(BuildContext context) {
    final month = recap.topMonth!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your biggest month', style: label),
        const SizedBox(height: 16),
        Text(recapMonthName(month.month), style: display),
        const SizedBox(height: 16),
        Text(recapPlaysLabel(month.plays), style: body),
        Text(recapMinutesText(month.listenedMs ~/ 60000), style: label),
      ],
    );
  }
}

class _Streak extends StatelessWidget {
  const _Streak({
    required this.recap,
    required this.display,
    required this.label,
    required this.body,
  });

  final Recap recap;
  final TextStyle? display;
  final TextStyle? label;
  final TextStyle? body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Longest streak', style: label),
        const SizedBox(height: 16),
        CountUp(
          value: recap.longestStreakDays,
          style: display,
          format: (n) => recapDayLabel(n),
        ),
        Text('in a row with music', style: body),
        const SizedBox(height: 24),
        Text(
          'You listened on ${recapDayLabel(recap.activeDays)} in total.',
          style: body,
        ),
      ],
    );
  }
}

class _FirstSong extends StatelessWidget {
  const _FirstSong({
    required this.recap,
    required this.headline,
    required this.label,
    required this.body,
  });

  final Recap recap;
  final TextStyle? headline;
  final TextStyle? label;
  final TextStyle? body;

  @override
  Widget build(BuildContext context) {
    final first = recap.firstPlay!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your first song', style: label),
        const SizedBox(height: 16),
        CoverArt(path: first.track.coverPath, size: 168, radius: Corners.l),
        const SizedBox(height: 16),
        Text(first.track.title, style: headline),
        Text(first.track.artist, style: body),
        const SizedBox(height: 8),
        Text('Played on ${recapDateText(first.playedAt)}', style: label),
      ],
    );
  }
}

class _NewArtists extends StatelessWidget {
  const _NewArtists({
    required this.recap,
    required this.display,
    required this.label,
  });

  final Recap recap;
  final TextStyle? display;
  final TextStyle? label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('New artists discovered', style: label),
        const SizedBox(height: 16),
        CountUp(value: recap.newArtists, style: display),
        Text('artists you heard for the first time', style: label),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({
    required this.recap,
    required this.tone,
    required this.headline,
    required this.body,
    required this.onShare,
    required this.sharing,
  });

  final Recap recap;
  final RecapTone tone;
  final TextStyle? headline;
  final TextStyle? body;
  final VoidCallback? onShare;
  final bool sharing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('That was ${recapPeriodTitle(recap.period)}', style: headline),
        const SizedBox(height: 20),
        RecapCollage(paths: recapCollagePaths(recap)),
        const SizedBox(height: 20),
        Text(
          '${recapMinutesText(recap.listenedMinutes)} listened · '
          '${recapPlaysLabel(recap.plays)}',
          style: body,
        ),
        const SizedBox(height: 32),
        FilledButton.icon(
          onPressed: sharing ? null : onShare,
          style: FilledButton.styleFrom(
            backgroundColor: tone.foreground,
            foregroundColor: tone.background,
          ),
          icon: sharing
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tone.background,
                  ),
                )
              : const Icon(Icons.ios_share),
          label: Text(sharing ? 'Preparing image' : 'Share my recap'),
        ),
      ],
    );
  }
}
