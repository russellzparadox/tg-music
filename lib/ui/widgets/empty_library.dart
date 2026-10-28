import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/device_music_providers.dart';
import '../../state/sources_providers.dart';
import '../../state/youtube_providers.dart';
import '../screens/chat_picker_screen.dart';
import '../screens/source_pages.dart';
import '../screens/youtube/yt_search_screen.dart';
import 'message_view.dart';

/// Library with no songs yet: the ways to get some, only the ones that are
/// available (Telegram is either connected or offered, YouTube Music only
/// while it is on).
class EmptyLibraryView extends ConsumerWidget {
  const EmptyLibraryView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telegramOn = ref.watch(telegramOnProvider);
    final ytOn = ref.watch(youTubeEnabledProvider);
    void push(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));
    return MessageView(
      icon: Icons.library_music_outlined,
      title: 'No songs yet',
      message: telegramOn
          ? 'Scan the music on this phone, or choose the Telegram chats that '
                'contain your music.'
          : 'Scan the music on this phone, or connect Telegram or YouTube Music.',
      action: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.tonal(
            onPressed: () => _scanDevice(context, ref),
            child: const Text('Scan music on this phone'),
          ),
          if (telegramOn)
            FilledButton.tonal(
              onPressed: () => push(const ChatPickerScreen()),
              child: const Text('Choose chats'),
            )
          else
            FilledButton.tonal(
              onPressed: () => push(const TelegramConnectScreen()),
              child: const Text('Connect Telegram'),
            ),
          if (ytOn)
            FilledButton.tonal(
              onPressed: () => push(const YtSearchScreen()),
              child: const Text('Explore YouTube Music'),
            ),
        ],
      ),
    );
  }

  /// Scans the phone for songs; the first scan also turns device music on.
  Future<void> _scanDevice(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await ref
        .read(deviceMusicServiceProvider)
        .rescan(askPermission: true);
    if (result.ok) {
      await ref.read(deviceMusicEnabledProvider.notifier).set(true);
    }
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          result.ok
              ? 'Found ${result.songCount} song${result.songCount == 1 ? '' : 's'} on this phone'
              : 'Allow access to music on this phone to find your songs.',
        ),
      ),
    );
  }
}
