import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/sleep_timer.dart';
import '../../state/sleep_providers.dart';
import '../theme/apple_style.dart';
import '../util/format.dart';
import 'player/apple_player.dart';
import 'sheet_dismiss.dart';

/// Minutes offered in the sleep timer sheet, before "End of track".
const List<int> sleepTimerMinutes = [5, 10, 15, 30, 45, 60];

/// Bottom sheet to start, change or turn off the sleep timer (feature C).
Future<void> showSleepTimerSheet(BuildContext context, WidgetRef ref) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  // Read once: the service lives as long as the provider container, and the
  // caller's ref may be gone by the time a chip is tapped.
  final service = ref.read(sleepTimerServiceProvider);

  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: !context.isApple,
    useSafeArea: true,
    // Apple style: a Liquid Glass panel over the art background.
    backgroundColor: context.isApple ? Colors.transparent : null,
    builder: (sheetContext) {
      void close() => Navigator.of(sheetContext).pop();
      void notify(String text) =>
          messenger?.showSnackBar(SnackBar(content: Text(text)));

      final body = Consumer(
        builder: (context, sheetRef, _) {
          final state =
              sheetRef.watch(sleepTimerStateProvider).value ?? service.state;
          final active = state.mode != SleepMode.off;
          final textTheme = Theme.of(context).textTheme;

          final t = context.layoutTokens;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Text('Sleep timer', style: textTheme.headlineSmall),
                  ),
                  AppleGroup(
                    children: [
                      for (final minutes in sleepTimerMinutes)
                        AppleCheckRow(
                          title: '$minutes minutes',
                          selected:
                              state.mode == SleepMode.duration &&
                              state.durationMinutes == minutes,
                          onTap: () {
                            close();
                            service.startDuration(Duration(minutes: minutes));
                            notify('Sleep timer set for $minutes minutes');
                          },
                        ),
                      AppleCheckRow(
                        title: 'End of track',
                        selected: state.mode == SleepMode.endOfTrack,
                        onTap: () {
                          close();
                          service.startEndOfTrack();
                          notify('Will stop after this track');
                        },
                      ),
                    ],
                  ),
                  if (active) ...[
                    const SizedBox(height: 16),
                    AppleGroup(
                      children: [
                        InkWell(
                          onTap: () {
                            close();
                            service.cancel();
                            notify('Sleep timer off');
                          },
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Center(
                              child: Text(
                                'Turn off timer',
                                style: textTheme.bodyLarge?.copyWith(
                                  color: t.accent,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Text(
                        _statusText(state),
                        style: textTheme.bodySmall,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
      return sheetContext.isApple ? AppleGlassSheet(child: body) : body;
    },
  );
}

String _statusText(SleepTimerState state) {
  if (state.fading) return 'Fading out';
  if (state.mode == SleepMode.endOfTrack) return 'Stops at end of track';
  return 'Stops in ${formatDuration(state.remaining ?? Duration.zero)}';
}
