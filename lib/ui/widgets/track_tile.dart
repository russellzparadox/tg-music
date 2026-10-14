import 'package:flutter/material.dart';

import '../../core/models/track.dart';
import '../../telegram/download_service.dart';
import '../theme/expressive_shapes.dart';
import '../util/format.dart';
import 'cover_art.dart';
import 'expressive_loader.dart';

/// One track row. Purely presentational: callers decide playback, menus and
/// whether this track is the one playing or downloading.
class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    this.onTap,
    this.onLongPress,
    this.onMore,
    this.isCurrent = false,
    this.download,
    this.trailing,
    this.selectionMode = false,
    this.selected = false,
  });

  final Track track;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;

  /// True for the track that is playing right now (highlighted).
  final bool isCurrent;

  /// The list is in multi-select mode: a check badge replaces the cover's
  /// corner, the More button and status icons are hidden.
  final bool selectionMode;

  /// Whether this row is part of the current selection (only read in
  /// [selectionMode]).
  final bool selected;

  /// Live download of this track's file (matched by file id by the caller).
  final DownloadProgress? download;

  /// Replaces the default trailing widgets (duration, status, more) when set.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final isDownloading = download != null;

    final scheme = theme.colorScheme;
    final rowColor = selectionMode
        ? (selected ? scheme.secondaryContainer : Colors.transparent)
        : (isCurrent ? scheme.secondaryContainer : Colors.transparent);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        color: rowColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          selected: isCurrent,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Stack(
            alignment: Alignment.center,
            children: [
              CoverArt(
                path: track.coverPath,
                trackId: track.id,
                size: 52,
                radius: Corners.l,
              ),
              if (isCurrent && !selectionMode)
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(Corners.l),
                  ),
                  child: Icon(Icons.graphic_eq_rounded, color: scheme.surface),
                ),
              if (selectionMode)
                PositionedDirectional(
                  end: -6,
                  bottom: -6,
                  child: _CheckBadge(selected: selected),
                ),
            ],
          ),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            trackSubtitle(track),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing:
              trailing ??
              (selectionMode
                  ? Text(
                      formatDuration(track.duration),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: muted,
                        fontFeatures: tabularFigures,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (track.favorite)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Icon(
                              Icons.favorite,
                              size: 16,
                              color: theme.colorScheme.error,
                            ),
                          ),
                        Text(
                          formatDuration(track.duration),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: muted,
                            fontFeatures: tabularFigures,
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (isDownloading)
                          download!.total == 0
                              ? const ExpressiveLoader(size: 20)
                              : SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    value: download!.fraction,
                                  ),
                                )
                        else if (track.isDownloaded)
                          Semantics(
                            label: 'Downloaded',
                            child: Icon(
                              Icons.download_done_rounded,
                              size: 16,
                              color: muted,
                            ),
                          ),
                        if (onMore != null)
                          IconButton(
                            tooltip: 'More',
                            icon: const Icon(Icons.more_vert),
                            onPressed: onMore,
                          ),
                      ],
                    )),
          onTap: onTap,
          onLongPress: onLongPress,
        ),
      ),
    );
    if (!selectionMode) return row;
    return Semantics(selected: selected, child: row);
  }
}

/// Check mark drawn over the cover's bottom-end corner in selection mode.
class _CheckBadge extends StatelessWidget {
  const _CheckBadge({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
      child: Icon(
        selected ? Icons.check_circle : Icons.circle_outlined,
        size: 24,
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
    );
  }
}
