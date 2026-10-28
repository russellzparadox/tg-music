import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/sleep_timer.dart';
import '../../state/sleep_providers.dart';
import '../theme/apple_style.dart';
import '../theme/oneui_style.dart';
import '../util/format.dart';
import 'player/apple_player.dart';
import 'sleep_timer_sheet.dart';

/// Now Playing sleep control (feature C).
///
/// Off: a 48 dp moon icon. Active: a stadium pill with the time left, or
/// "End of track", or "Fading out" during the last 10 seconds. When its slot
/// is narrow the pill collapses to an icon and a short "12m" label.
///
/// It returns a [Flexible] so it can sit in the secondary controls Row next
/// to four other buttons and give the pill room to shrink. Off, it is a round
/// button like the others (glass in the Apple style, tonal in Material); while
/// active it is a brighter pill.
class SleepTimerButton extends ConsumerWidget {
  const SleepTimerButton({super.key});

  /// Below this slot width the pill shows only the icon and "12m".
  static const double _timeLabelWidth = 100;

  /// "End of track" and "Fading out" need more room; below this they collapse
  /// to the icon (the tooltip and spoken label carry the text).
  static const double _textLabelWidth = 150;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state =
        ref.watch(sleepTimerStateProvider).value ??
        ref.read(sleepTimerServiceProvider).state;

    if (state.mode == SleepMode.off) {
      return Expanded(
        child: Center(
          child: AppleGlassButton(
            icon: Icons.bedtime_outlined,
            tooltip: 'Sleep timer',
            onPressed: () => showSleepTimerSheet(context, ref),
          ),
        ),
      );
    }

    final remaining = state.remaining ?? Duration.zero;
    final fading = state.fading;
    final label = fading
        ? 'Fading out'
        : state.mode == SleepMode.endOfTrack
        ? 'End of track'
        : formatDuration(remaining);
    final compactLabel = fading || state.mode == SleepMode.endOfTrack
        ? null
        : remaining.inMinutes > 0
        ? '${remaining.inMinutes}m'
        : '${remaining.inSeconds}s';

    final scheme = Theme.of(context).colorScheme;
    // Apple style: a translucent white pill over the art background; Material:
    // a secondary container pill.
    final onPill = context.isApple || context.isOneUi
        ? OnArt.primary
        : scheme.onSecondaryContainer;
    final textStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(color: onPill, fontFeatures: tabularFigures);

    // Active timer: a brighter pill with the time left.
    // The pill gets two slots of the row while active; whether it is compact
    // depends on the room it really got, not on the screen width.
    return Flexible(
      flex: 2,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth <
              (compactLabel == null ? _textLabelWidth : _timeLabelWidth);
          return Center(
            child: AppleGlassPill(
              tooltip: _spokenLabel(state),
              selected: true,
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16),
              onPressed: () => showSleepTimerSheet(context, ref),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.bedtime_rounded, size: 18, color: onPill),
                  if (compact) ...[
                    if (compactLabel != null) ...[
                      const SizedBox(width: 4),
                      Text(compactLabel, style: textStyle),
                    ],
                  ] else ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textStyle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// "Sleep timer, 12 minutes 34 seconds left, double tap to change".
  static String _spokenLabel(SleepTimerState state) {
    if (state.fading) {
      return 'Sleep timer, fading out, double tap to change';
    }
    if (state.mode == SleepMode.endOfTrack) {
      return 'Sleep timer, stops at the end of this track, double tap to change';
    }
    final left = state.remaining ?? Duration.zero;
    final minutes = left.inMinutes;
    final seconds = left.inSeconds.remainder(60);
    String plural(int n, String unit) => '$n $unit${n == 1 ? '' : 's'}';
    final spoken = minutes > 0
        ? '${plural(minutes, 'minute')} ${plural(seconds, 'second')}'
        : plural(seconds, 'second');
    return 'Sleep timer, $spoken left, double tap to change';
  }
}
