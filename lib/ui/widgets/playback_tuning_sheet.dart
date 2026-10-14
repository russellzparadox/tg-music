import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Speed, pitch and playback options. Stub: a sheet with only its title.
Future<void> showPlaybackTuningSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Text(
          'Playback tuning',
          style: Theme.of(ctx).textTheme.titleLarge,
        ),
      ),
    ),
  );
}
