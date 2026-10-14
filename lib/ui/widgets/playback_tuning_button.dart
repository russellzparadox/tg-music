import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'playback_tuning_sheet.dart';

/// Opens the playback tuning sheet from Now Playing. The tuning package adds
/// the filled style when a non-default value is active.
class PlaybackTuningButton extends ConsumerWidget {
  const PlaybackTuningButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton(
      tooltip: 'Playback speed and tuning',
      icon: const Icon(Icons.tune_rounded),
      onPressed: () => showPlaybackTuningSheet(context, ref),
    );
  }
}
