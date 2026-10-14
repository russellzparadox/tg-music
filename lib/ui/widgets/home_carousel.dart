import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/ui_providers.dart';
import '../theme/expressive_shapes.dart';
import 'cover_art.dart';
import 'track_actions.dart';

/// Width of one carousel item and its cover.
const double _itemWidth = 140;

/// Height of the horizontal list: cover plus two text lines, with room for
/// larger text.
const double homeCarouselHeight = 208;

/// One Home section: a header row and a horizontal row of flat cover items.
class HomeCarousel extends ConsumerWidget {
  const HomeCarousel({
    super.key,
    required this.title,
    required this.tracks,
    required this.onPlay,
    this.trailing,
  });

  final String title;
  final List<Track> tracks;

  /// Called with the tapped item's index; the caller plays the section.
  final void Function(int index) onPlay;

  /// Optional header action (e.g. a "History" text button).
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentId = ref.watch(currentTrackIdProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(title: title, trailing: trailing),
        SizedBox(
          height: homeCarouselHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: tracks.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) => _CarouselItem(
              track: tracks[i],
              isCurrent: tracks[i].id == currentId,
              onTap: () => onPlay(i),
              onLongPress: () => showTrackActions(context, ref, tracks[i]),
            ),
          ),
        ),
      ],
    );
  }
}

/// Section title (Title Medium, 16 dp start gutter) with an optional action.
class HomeSectionHeader extends StatelessWidget {
  const HomeSectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

class _CarouselItem extends StatelessWidget {
  const _CarouselItem({
    required this.track,
    required this.isCurrent,
    required this.onTap,
    required this.onLongPress,
  });

  final Track track;
  final bool isCurrent;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: 'Play ${track.title} by ${track.artist}',
      excludeSemantics: true,
      child: SizedBox(
        width: _itemWidth,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(Corners.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  CoverArt(
                    path: track.coverPath,
                    trackId: track.id,
                    size: _itemWidth,
                    radius: Corners.lg,
                  ),
                  // Same "now playing" glyph as TrackTile.
                  if (isCurrent)
                    Container(
                      width: _itemWidth,
                      height: _itemWidth,
                      decoration: BoxDecoration(
                        color: scheme.onSurface.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(Corners.lg),
                      ),
                      child: Icon(
                        Icons.graphic_eq_rounded,
                        color: scheme.surface,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                track.title,
                style: theme.textTheme.titleSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                track.artist,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
