import 'package:flutter/material.dart';

import '../../core/models/library_query.dart';
import '../theme/apple_style.dart';
import '../theme/oneui_style.dart';
import '../util/format.dart';
import 'apple_list.dart';
import 'cover_art.dart';
import 'glass/glass_motion.dart';

/// Row for an artist / genre / year group.
class GroupListTile extends StatelessWidget {
  const GroupListTile({
    super.key,
    required this.group,
    required this.onTap,
    this.staggerIndex,
  });

  /// Apple style: list position for the one-time fade-and-rise entrance.
  final int? staggerIndex;
  final LibraryGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final parts = [
      songCountLabel(group.trackCount),
      if (group.totalDuration > Duration.zero) _totalLabel(group.totalDuration),
    ];
    final t = context.apple;
    if (t != null) {
      // Apple Music library row: round art, 17 title, 13 secondary, chevron
      // and a hairline that starts at the text.
      final theme = Theme.of(context);
      final row = InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 16, end: 12),
                child: Row(
                  children: [
                    ClipOval(
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: CoverArt(
                          path: group.coverPath,
                          size: 48,
                          radius: 0,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            group.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            group.subtitle == null
                                ? parts.join(' · ')
                                : '${group.subtitle} · ${parts.join(' · ')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const AppleChevron(),
                  ],
                ),
              ),
            ),
            if (!context.isOneUi)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 76,
                color: t.separator,
              ),
          ],
        ),
      );
      return staggerIndex == null
          ? row
          : StaggerIn(index: staggerIndex!, id: group.key, child: row);
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: ClipOval(
        child: SizedBox(
          width: 52,
          height: 52,
          child: CoverArt(path: group.coverPath, size: 52, radius: 16),
        ),
      ),
      title: Text(group.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        group.subtitle == null
            ? parts.join(' · ')
            : '${group.subtitle} · ${parts.join(' · ')}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: onTap,
    );
  }
}

/// Total runtime of a group in words ("1 h 2 min", "15 min 25 s"), so it does
/// not read as a clock time next to the song count. Per-track times keep
/// [formatDuration].
String _totalLabel(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final sec = d.inSeconds.remainder(60);
  if (h > 0) return m > 0 ? '$h h $m min' : '$h h';
  if (m > 0) return sec > 0 ? '$m min $sec s' : '$m min';
  return '$sec s';
}

/// Album tile for the 2-column grid.
class GroupCard extends StatelessWidget {
  const GroupCard({
    super.key,
    required this.group,
    required this.onTap,
    this.staggerIndex,
  });

  /// Apple style: grid position for the one-time fade-and-rise entrance.
  final int? staggerIndex;
  final LibraryGroup group;
  final VoidCallback onTap;

  /// Height of the text under the cover: padding, the title (two lines in the
  /// Apple grid, one on cards) and a one-line subtitle, scaled with the user's font size.
  static double textBlockHeight(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle? s) =>
        scaler.scale(s?.fontSize ?? 14) * (s?.height ?? 1.4);
    // +4 absorbs rounding and font ascent differences between devices.
    if (context.isApple) {
      return 8 + line(theme.titleSmall) * 2 + 2 + line(theme.bodySmall) + 4;
    }
    // The card titles hold one line, so no empty band under short names.
    return 10 + line(theme.titleSmall) + 2 + line(theme.bodySmall) + 12 + 4;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (context.isApple) {
      // Apple Music grid item: square art, no card, 15 medium title and a
      // 13 secondary line underneath.
      final tile = InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: context.apple!.separator.withValues(alpha: 0.15),
                    width: 0.5,
                  ),
                ),
                child: CoverArt(
                  path: group.coverPath,
                  icon: Icons.album,
                  radius: 8,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    group.subtitle ?? songCountLabel(group.trackCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
      // Press: the tile springs down a touch and back.
      final pressable = Pressable(child: tile);
      return staggerIndex == null
          ? pressable
          : StaggerIn(index: staggerIndex!, id: group.key, child: pressable);
    }
    return Card.filled(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: CoverArt(
                path: group.coverPath,
                icon: Icons.album,
                radius: 20,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    group.subtitle ?? songCountLabel(group.trackCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
