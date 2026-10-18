import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/playback_tuning.dart';
import '../../state/tuning_providers.dart';
import '../theme/apple_style.dart';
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
    const icon = Icon(Icons.tune_rounded);
    const tooltip = 'Playback speed and tuning';
    void open() => showPlaybackTuningSheet(context, ref);
    if (context.isApple) {
      // A plain glyph on the art background, backed when a value is changed.
      return AppleGlyphButton(
        icon: Icons.tune_rounded,
        tooltip: tooltip,
        size: 24,
        color: OnArt.secondary,
        selected: !settings.isDefault,
        onPressed: open,
      );
    }
    if (settings.isDefault) {
      return IconButton(tooltip: tooltip, icon: icon, onPressed: open);
    }
    return IconButton.filledTonal(
      tooltip: tooltip,
      icon: icon,
      onPressed: open,
    );
  }
}
