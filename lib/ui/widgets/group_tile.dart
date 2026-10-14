import 'package:flutter/material.dart';

import '../../core/models/library_query.dart';
import '../util/format.dart';
import 'cover_art.dart';

/// Row for an artist / genre / year group.
class GroupListTile extends StatelessWidget {
  const GroupListTile({super.key, required this.group, required this.onTap});

  final LibraryGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final parts = [
      songCountLabel(group.trackCount),
      if (group.totalDuration > Duration.zero)
        formatDuration(group.totalDuration),
    ];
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

/// Album tile for the 2-column grid.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.group, required this.onTap});

  final LibraryGroup group;
  final VoidCallback onTap;

  /// Height of the text under the cover: padding, a two-line title and a
  /// one-line subtitle, scaled with the user's font size.
  static double textBlockHeight(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle? s) =>
        scaler.scale(s?.fontSize ?? 14) * (s?.height ?? 1.4);
    // +4 absorbs rounding and font ascent differences between devices.
    return 10 + line(theme.titleSmall) * 2 + 2 + line(theme.bodySmall) + 12 + 4;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                    maxLines: 2,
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
