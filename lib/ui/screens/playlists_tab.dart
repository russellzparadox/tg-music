import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/message_view.dart';

/// Stub (P0b): Home tab 4, empty state only. Wave 2 package B replaces the body.
class PlaylistsTab extends ConsumerWidget {
  const PlaylistsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const MessageView(
      icon: Icons.queue_music_rounded,
      title: 'No playlists yet',
      message: 'Create one to group songs your way.',
    );
  }
}
