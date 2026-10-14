import 'package:flutter/material.dart';

import '../../core/models/track.dart';
import '../../telegram/download_service.dart';
import '../util/format.dart';
import '../theme/expressive_shapes.dart';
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
  });

  final Track track;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;

  /// True for the track that is playing right now (highlighted).
  final bool isCurrent;

  /// Active download event; the tile shows progress only when it is this track.
  final DownloadProgress? download;

  /// Replaces the default trailing widgets (duration, status, more) when set.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final isDownloading = download != null && download!.trackId == track.id;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1.5),
      child: Material(
        color: isCurrent
            ? theme.colorScheme.secondaryContainer
            : theme.colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          selected: isCurrent,
          leading: CoverArt(
            path: track.coverPath,
            size: 52,
            radius: Corners.l,
          ),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${track.artist} · ${track.album}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing:
              trailing ??
              Row(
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
                    style: theme.textTheme.labelMedium?.copyWith(color: muted),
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
                  else
                    Tooltip(
                      message: track.isDownloaded
                          ? 'Downloaded'
                          : 'Not downloaded yet',
                      child: Icon(
                        track.isDownloaded
                            ? Icons.download_done_outlined
                            : Icons.cloud_outlined,
                        size: 18,
                        color: track.isDownloaded
                            ? theme.colorScheme.primary
                            : muted,
                      ),
                    ),
                  if (onMore != null)
                    IconButton(
                      tooltip: 'More',
                      icon: const Icon(Icons.more_vert),
                      onPressed: onMore,
                    ),
                ],
              ),
          onTap: onTap,
          onLongPress: onLongPress,
        ),
      ),
    );
  }
}
