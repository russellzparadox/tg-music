import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/playback_tuning.dart';
import '../../state/tuning_providers.dart';
import 'player/apple_player.dart';
import 'playback_tuning_sheet.dart';

/// Opens the playback tuning sheet from Now Playing. Filled tonal while any
/// value differs from the defaults, so a changed speed is never a surprise.
class PlaybackTuningButton extends ConsumerWidget {
  const PlaybackTuningButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(tuningSettingsProvider).value ?? TuningSettings.defaults;
    // A round button like its neighbours, brighter when a value is changed.
    return AppleGlassButton(
      icon: Icons.tune_rounded,
      tooltip: 'Playback speed and tuning',
      selected: !settings.isDefault,
      onPressed: () => showPlaybackTuningSheet(context, ref),
    );
  }
}
