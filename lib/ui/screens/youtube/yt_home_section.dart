import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/network_providers.dart';
import '../../../state/yt_account_providers.dart';
import '../../../state/youtube_providers.dart';
import '../../theme/expressive_shapes.dart';
import '../../widgets/home_carousel.dart';
import '../../widgets/youtube/yt_widgets.dart';
import 'yt_account_actions.dart';
import 'yt_library_screen.dart';
import 'yt_search_screen.dart';
import 'yt_status_views.dart';

/// The "YouTube Music" block of Home: a search entry point and the home feed
/// shelves. The saved feed shows at once; the fresh one replaces it when it
/// arrives. Shows nothing while YouTube Music is off.
class YtHomeSection extends ConsumerWidget {
  const YtHomeSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(youTubeEnabledProvider)) return const SizedBox.shrink();
    // Starts the account work (account header, liked songs) once per run.
    ref.watch(ytAccountBootProvider);
    final signedIn = ref.watch(ytAuthProvider).isSignedIn;
    final online = ref.watch(networkOnlineProvider);
    final offlineIds =
        ref.watch(ytOfflineIdsProvider).value ?? const <String>{};
    final async = ref.watch(ytHomeFeedProvider);
    final view = async.value;
    final data = view?.data;
    // A failure from the stream (cached or not) or from the provider itself.
    final error = view?.error ?? (async.hasError ? async.error : null);
    void retry() => ref.invalidate(ytHomeFeedProvider);

    void openSearch() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const YtSearchScreen()),
    );
    void openLibrary() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const YtLibraryScreen()),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeSectionHeader(
          title: 'YouTube Music',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (signedIn)
                IconButton(
                  tooltip: 'Your YouTube Music library',
                  icon: const Icon(Icons.library_music_outlined),
                  onPressed: openLibrary,
                )
              else
                TextButton(
                  onPressed: () => signInToYtMusic(context, ref),
                  child: const Text('Sign in'),
                ),
              IconButton(
                tooltip: 'Search YouTube Music',
                icon: const Icon(Icons.search_rounded),
                onPressed: openSearch,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _SearchEntry(onTap: openSearch),
        ),
        if (!online || (view?.offline ?? false)) const YtOfflineNote(),
        const SizedBox(height: 8),
        if (data != null && data.shelves.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final shelf in data.shelves)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: YtShelfRow(
                    title: shelf.title,
                    items: shelf.items,
                    playable: (item) => ytItemPlayable(
                      item,
                      online: online,
                      offlineIds: offlineIds,
                    ),
                  ),
                ),
            ],
          )
        else if (error != null)
          // Failed with nothing saved: the reason, with Retry.
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: YtFailedView(error: error, onRetry: retry),
          )
        else if (data != null)
          // Answered, but no shelf could be read: say so, with Retry.
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: YtNothingView(onRetry: retry),
          )
        else
          const SizedBox(
            height: homeCarouselHeight,
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }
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
