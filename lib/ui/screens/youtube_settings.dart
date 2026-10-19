import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/youtube_providers.dart';
import '../util/errors.dart';
import '../widgets/apple_list.dart';

/// The "YouTube Music" group of the settings screen: on/off, autoplay of
/// similar songs and clearing the stream cache.
class YouTubeSettingsGroup extends ConsumerWidget {
  const YouTubeSettingsGroup({super.key, required this.leadingFor});

  /// The settings screen's leading-icon builder, so every style matches.
  final Widget Function(IconData icon) leadingFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(youTubeEnabledProvider);
    final autoplay = ref.watch(youTubeAutoplayProvider);
    return AppleGroup(
      header: 'YouTube Music',
      separatorInset: 60,
      footer: 'YouTube Music is unofficial: it can stop working when YouTube '
          'changes its service.',
      children: [
        SwitchListTile(
          secondary: leadingFor(Icons.play_circle_outline_rounded),
          title: const Text('YouTube Music'),
          subtitle: const Text(
            'Search and play YouTube Music songs. Off hides every YouTube '
            'screen and song.',
          ),
          value: on,
          onChanged: (v) => ref.read(youTubeEnabledProvider.notifier).set(v),
        ),
        if (on) ...[
          SwitchListTile(
            secondary: leadingFor(Icons.auto_awesome_outlined),
            title: const Text('Autoplay similar songs'),
            subtitle: const Text(
              'When a YouTube song ends the queue, add songs like it.',
            ),
            value: autoplay,
            onChanged: (v) =>
                ref.read(youTubeAutoplayProvider.notifier).set(v),
          ),
          ListTile(
            leading: leadingFor(Icons.cleaning_services_outlined),
            title: const Text('Clear stream cache'),
            subtitle: const Text('Played songs play again from YouTube'),
            onTap: () => _clearCache(context, ref),
          ),
        ],
      ],
    );
  }

  Future<void> _clearCache(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final removed = await ref.read(ytPlaybackProvider).clearStreamCache();
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            removed == 0
                ? 'The stream cache is already empty'
                : 'Stream cache cleared ($removed file${removed == 1 ? '' : 's'})',
          ),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(friendlyError(e)),
        ),
      );
    }
  }
}
