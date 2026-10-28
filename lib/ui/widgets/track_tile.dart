import 'package:flutter/material.dart';

import '../../core/models/track.dart';
import '../../telegram/download_service.dart';
import '../theme/apple_style.dart';
import '../theme/oneui_style.dart';
import '../theme/expressive_shapes.dart';
import '../util/format.dart';
import 'cover_art.dart';
import 'apple_list.dart';
import 'glass/glass_motion.dart';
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
    this.staggerIndex,
    this.unavailable = false,
    this.subtitle,
  });

  final Track track;

  /// Replaces the default "Artist · Album" line, e.g. to drop what the page
  /// header already says.
  final String? subtitle;

  /// The song cannot play right now: the cover and title are dimmed, while the
  /// trailing widget (for example "Not available offline") keeps full contrast.
  final bool unavailable;

  /// Apple style: position in the list, to fade-and-rise the row in once on
  /// first appearance (null = no entrance animation).
  final int? staggerIndex;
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

  /// Dims the cover and title of an [unavailable] row only.
  Widget _dim(Widget child) =>
      unavailable ? Opacity(opacity: 0.4, child: child) : child;

  /// Apple Music row: 48 cover (6 radius), 17 title, 13 secondary line,
  /// trailing ellipsis, hairline separator starting at the text. The playing
  /// row's title turns accent with an animated bars glyph over the cover.
  Widget _buildApple(BuildContext context, AppleTokens t) {
    final theme = Theme.of(context);
    final highlight = selectionMode && selected;
    Widget? trailingW = trailing;
    trailingW ??= selectionMode
        ? Text(
            formatDuration(track.duration),
            style: theme.textTheme.bodySmall?.copyWith(
              fontFeatures: tabularFigures,
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (track.favorite)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Icon(Icons.favorite, size: 14, color: t.accent),
                ),
              // Fixed 20px slot: the status never resizes the row.
              SizedBox(
                width: 20,
                height: 20,
                child: Center(
                  child: download != null
                      ? (download!.total == 0
                            ? const ExpressiveLoader(size: 20)
                            : SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  value: download!.fraction,
                                ),
                              ))
                      : track.isDownloaded
                      ? Semantics(
                          label: 'Downloaded',
                          child: Icon(
                            Icons.arrow_circle_down_rounded,
                            size: 16,
                            color: t.secondaryLabel,
                          ),
                        )
                      : null,
                ),
              ),
              if (onMore != null)
                IconButton(
                  tooltip: 'More',
                  color: t.label,
                  icon: const Icon(Icons.more_horiz_rounded),
                  onPressed: onMore,
                ),
            ],
          );
    final row = Material(
      color: highlight ? t.fill : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
                child: Row(
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        _dim(
                          CoverArt(
                            path: track.coverPath,
                            trackId: track.id,
                            url: track.coverUrl,
                            size: 48,
                            radius: AppleTokens.artRadius,
                          ),
                        ),
                        if (isCurrent && !selectionMode)
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(
                                AppleTokens.artRadius,
                              ),
                            ),
                            child: const Center(
                              child: AppleNowPlayingBars(color: Colors.white),
                            ),
                          ),
                        if (selectionMode)
                          PositionedDirectional(
                            end: -6,
                            bottom: -6,
                            child: _CheckBadge(selected: selected),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _dim(
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: isCurrent ? t.accent : t.label,
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle ?? trackSubtitle(track),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    // A custom trailing (a label) may be wider than the row
                    // leaves it; it then wraps instead of overflowing.
                    trailing == null ? trailingW : Flexible(child: trailingW),
                    if (selectionMode || trailing != null)
                      const SizedBox(width: 12),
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
      ),
    );
    if (!selectionMode) return row;
    return Semantics(selected: selected, child: row);
  }

  @override
  Widget build(BuildContext context) {
    final apple = context.apple;
    if (apple != null) {
      final row = _buildApple(context, apple);
      return staggerIndex == null
          ? row
          : StaggerIn(index: staggerIndex!, id: track.id, child: row);
    }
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
          // Material: 8 here plus the 8 outside lines the cover up at the 16 dp
          // gutter of the pills and headers; One UI sits inside a card.
          contentPadding: EdgeInsets.symmetric(
            horizontal: context.isOneUi ? 12 : 8,
          ),
          leading: Stack(
            alignment: Alignment.center,
            children: [
              _dim(
                CoverArt(
                  path: track.coverPath,
                  trackId: track.id,
                  url: track.coverUrl,
                  size: 52,
                  radius: Corners.l,
                ),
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
          title: _dim(
            Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          subtitle: Text(
            subtitle ?? trackSubtitle(track),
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
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: Icon(
                              Icons.favorite,
                              size: 16,
                              color: theme.colorScheme.error,
                            ),
                          ),
                        // Fixed 20px slot: the status never resizes the row.
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: Center(
                            child: isDownloading
                                ? (download!.total == 0
                                      ? const ExpressiveLoader(size: 20)
                                      : SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            value: download!.fraction,
                                          ),
                                        ))
                                : track.isDownloaded
                                ? Semantics(
                                    label: 'Downloaded',
                                    child: Icon(
                                      Icons.download_done_rounded,
                                      size: 16,
                                      color: muted,
                                    ),
                                  )
                                : null,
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
