import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/youtube_providers.dart';
import '../../theme/expressive_shapes.dart';
import '../../widgets/home_carousel.dart';
import '../../widgets/youtube/yt_widgets.dart';
import 'yt_search_screen.dart';

/// The "YouTube Music" block of Home: a search entry point and the home feed
/// shelves. Shows nothing while YouTube Music is off.
class YtHomeSection extends ConsumerWidget {
  const YtHomeSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(youTubeEnabledProvider)) return const SizedBox.shrink();
    final feed = ref.watch(ytHomeFeedProvider);

    void openSearch() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const YtSearchScreen()),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeSectionHeader(
          title: 'YouTube Music',
          trailing: IconButton(
            tooltip: 'Search YouTube Music',
            icon: const Icon(Icons.search_rounded),
            onPressed: openSearch,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _SearchEntry(onTap: openSearch),
        ),
        const SizedBox(height: 8),
        feed.when(
          loading: () => const SizedBox(
            height: homeCarouselHeight,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => _FeedError(
            onRetry: () => ref.invalidate(ytHomeFeedProvider),
          ),
          data: (data) => data.shelves.isEmpty
              ? _FeedError(onRetry: () => ref.invalidate(ytHomeFeedProvider))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final shelf in data.shelves)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: YtShelfRow(title: shelf.title, items: shelf.items),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _FeedError extends StatelessWidget {
  const _FeedError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 240,
    child: YtErrorView(onRetry: onRetry),
  );
}

/// A search-box look that opens the search screen.
class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Search YouTube Music',
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Corners.l),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Corners.l),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Songs, albums, artists',
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
