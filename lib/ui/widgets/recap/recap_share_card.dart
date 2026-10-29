import 'package:flutter/material.dart';

import '../../../data/recap_dao.dart';
import '../../util/format.dart';
import 'count_up.dart';
import 'recap_collage.dart';
import 'recap_helpers.dart';

/// Logical size of the share card. Rendered at pixel ratio 2 it is exactly
/// 1080 x 1920 px, the story size.
const Size recapShareSize = Size(540, 960);

/// Pixel ratio that turns [recapShareSize] into a 1080 x 1920 image.
const double recapShareRatio = 2;

/// Cover tile width on the share card. Also the width the renderer decodes
/// covers at, so the card does not wait on a second decode.
const double recapShareCoverSize = 112;

/// The image sent with the recap: one frame of the story summary, with no
/// animation and no controls. Drawn in the app theme's colours.
class RecapShareCard extends StatelessWidget {
  const RecapShareCard({super.key, required this.recap});

  final Recap recap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = scheme.onPrimaryContainer;
    final muted = fg.withValues(alpha: 0.75);
    final period = recapPeriodTitle(recap.period);

    TextStyle? style(TextStyle? s, {double? size, FontWeight? weight}) =>
        s?.copyWith(
          color: fg,
          fontSize: size,
          fontWeight: weight,
          fontFeatures: tabularFigures,
        );

    Widget stat(String label, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style(theme.textTheme.titleLarge, weight: FontWeight.w600),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
        ],
      ),
    );

    final topSong = recap.topSongs.isEmpty ? null : recap.topSongs.first;
    final topArtist = recap.topArtists.isEmpty ? null : recap.topArtists.first;
    final topGenre = recap.topGenres.isEmpty ? null : recap.topGenres.first;
    final month = recap.topMonth;

    return SizedBox(
      width: recapShareSize.width,
      height: recapShareSize.height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [scheme.primaryContainer, scheme.surface],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(36, 72, 36, 56),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('TG Music', style: style(theme.textTheme.labelLarge)),
              const SizedBox(height: 8),
              Text(
                'My $period in music',
                style: style(
                  theme.textTheme.headlineLarge,
                  weight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 28),
              RecapCollage(
                paths: recapCollagePaths(recap),
                size: recapShareCoverSize,
              ),
              const SizedBox(height: 36),
              CountUp(
                value: recap.listenedMinutes,
                animate: false,
                style: style(theme.textTheme.displayLarge, size: 88),
                format: recapMinutesText,
              ),
              Text(
                'listened',
                style: theme.textTheme.titleLarge?.copyWith(color: muted),
              ),
              const SizedBox(height: 32),
              Row(
                children: [
                  stat('plays', '${recap.plays}'),
                  stat('songs', '${recap.distinctSongs}'),
                  stat('day streak', '${recap.longestStreakDays}'),
                ],
              ),
              const SizedBox(height: 28),
              if (topSong != null)
                _line(context, 'Top song', topSong.track.title, fg, muted),
              if (topArtist != null)
                _line(context, 'Top artist', topArtist.name, fg, muted),
              if (topGenre != null)
                _line(context, 'Top genre', topGenre.name, fg, muted),
              if (month != null)
                _line(
                  context,
                  'Biggest month',
                  recapMonthName(month.month),
                  fg,
                  muted,
                ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(
    BuildContext context,
    String label,
    String value,
    Color fg,
    Color muted,
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Text(label, style: theme.textTheme.bodyLarge?.copyWith(color: muted)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
