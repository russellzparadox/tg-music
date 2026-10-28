import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../player/automix.dart';
import '../../state/fade_providers.dart';
import '../theme/apple_style.dart';
import 'player/apple_player.dart';
import 'sheet_dismiss.dart';

/// Short text for a transition setting, as shown on the settings row.
String transitionLabel(FadeLength length) => switch (length) {
  FadeLength.off => 'Off',
  FadeLength.automix =>
    'AutoMix · ${FadePrefs.mixStyle == MixStyle.dj ? 'DJ' : 'Smooth'}',
  _ => 'Crossfade ${length.seconds} s',
};

/// The "Song transitions" sheet: how one song flows into the next.
Future<void> showTransitionsSheet(BuildContext context) => showAppSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: !context.isApple,
  useSafeArea: true,
  backgroundColor: context.isApple ? Colors.transparent : null,
  builder: (ctx) => ctx.isApple
      ? const AppleGlassSheet(child: TransitionsSheet())
      : const TransitionsSheet(),
);

class TransitionsSheet extends StatefulWidget {
  const TransitionsSheet({super.key});

  @override
  State<TransitionsSheet> createState() => _TransitionsSheetState();
}

class _TransitionsSheetState extends State<TransitionsSheet> {
  Future<void> _choose(FadeLength option) async {
    await FadePrefs.set(option);
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = FadePrefs.current;
    final reduce = MediaQuery.disableAnimationsOf(context);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(
                'Song transitions',
                style: theme.textTheme.headlineSmall,
              ),
            ),
            AppleGroup(
              children: [
                for (final o in FadeLength.values)
                  AppleCheckRow(
                    title: o == FadeLength.automix
                        ? 'AutoMix'
                        : (o == FadeLength.off
                              ? 'Off'
                              : 'Crossfade ${o.seconds} s'),
                    subtitle: o == FadeLength.automix
                        ? 'Blends songs on the beat like a DJ, matching '
                              'tempo and picking where to mix.'
                        : null,
                    selected: o == current,
                    onTap: () => _choose(o),
                  ),
              ],
            ),
            AnimatedSize(
              duration: reduce
                  ? Duration.zero
                  : const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: current.isAutoMix
                  ? _AutoMixOptions(onChanged: () => setState(() {}))
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

class _AutoMixOptions extends StatelessWidget {
  const _AutoMixOptions({required this.onChanged});

  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final dj = FadePrefs.mixStyle == MixStyle.dj;
    final pick = FadePrefs.nextSong == NextSongMode.autoMixChoose;

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    Widget help(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(color: muted),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading('Style'),
        SizedBox(
          width: double.infinity,
          child: context.isApple
              ? _appleSegments<MixStyle>(
                  const {MixStyle.smooth: 'Smooth', MixStyle.dj: 'DJ'},
                  FadePrefs.mixStyle,
                  (v) async {
                    await FadePrefs.setMixStyle(v);
                    onChanged();
                  },
                )
              : SegmentedButton<MixStyle>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: MixStyle.smooth,
                      label: Text('Smooth'),
                    ),
                    ButtonSegment(value: MixStyle.dj, label: Text('DJ')),
                  ],
                  selected: {FadePrefs.mixStyle},
                  onSelectionChanged: (v) async {
                    await FadePrefs.setMixStyle(v.first);
                    onChanged();
                  },
                ),
        ),
        help(
          dj
              ? 'May leave a song early, at a phrase break, when the next '
                    'one fits well.'
              : 'Always blends in the last seconds of each song.',
        ),
        heading('Next song'),
        SizedBox(
          width: double.infinity,
          child: context.isApple
              ? _appleSegments<NextSongMode>(
                  const {
                    NextSongMode.followQueue: 'My queue',
                    NextSongMode.autoMixChoose: 'AutoMix picks',
                  },
                  FadePrefs.nextSong,
                  (v) async {
                    await FadePrefs.setNextSong(v);
                    onChanged();
                  },
                )
              : SegmentedButton<NextSongMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: NextSongMode.followQueue,
                      label: Text('My queue'),
                    ),
                    ButtonSegment(
                      value: NextSongMode.autoMixChoose,
                      label: Text('AutoMix picks'),
                    ),
                  ],
                  selected: {FadePrefs.nextSong},
                  onSelectionChanged: (v) async {
                    await FadePrefs.setNextSong(v.first);
                    onChanged();
                  },
                ),
        ),
        help(
          pick
              ? 'Chooses the best-fitting downloaded song and puts it in Up '
                    'next.'
              : 'Plays your queue in order.',
        ),
        help(
          'Songs that are not downloaded or analyzed yet get a normal '
          'crossfade.',
        ),
      ],
    );
  }
}

/// Apple style: an iOS sliding segmented control, tinted to sit on the dark
/// glass sheet.
Widget _appleSegments<T extends Object>(
  Map<T, String> labels,
  T selected,
  ValueChanged<T> onChanged,
) {
  return Builder(
    builder: (context) => CupertinoSlidingSegmentedControl<T>(
      groupValue: selected,
      thumbColor: const Color(0x33FFFFFF),
      backgroundColor: const Color(0x1AFFFFFF),
      children: {
        for (final e in labels.entries)
          e.key: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              e.value,
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: Colors.white),
            ),
          ),
      },
      onValueChanged: (v) {
        if (v != null) onChanged(v);
      },
    ),
  );
}
