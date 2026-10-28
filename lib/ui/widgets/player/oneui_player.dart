import 'package:flutter/material.dart';

import '../../theme/oneui_style.dart';
import 'on_art.dart';

/// One UI play / pause: a 64 dp filled white circle with a dark glyph (spec
/// item 5). A spinner replaces the glyph while the track is loading.
class OneUiPlayButton extends StatelessWidget {
  const OneUiPlayButton({
    super.key,
    required this.playing,
    required this.loading,
    required this.onPressed,
    this.size = 64,
  });

  final bool playing;
  final bool loading;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final glyph = OneUiTokens.light.label;
    return Tooltip(
      message: playing ? 'Pause' : 'Play',
      child: Material(
        color: OnArt.primary,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: loading
                  ? SizedBox(
                      width: size * 0.36,
                      height: size * 0.36,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: glyph,
                      ),
                    )
                  : AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey(playing),
                        size: size * 0.5,
                        color: glyph,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One UI scrubber: a 4 dp track, white fill and a small round thumb (spec
/// item 5). Values are milliseconds, as [WavySeekBar] uses them.
class OneUiSeekBar extends StatelessWidget {
  const OneUiSeekBar({
    super.key,
    required this.value,
    required this.max,
    required this.semanticValue,
    this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
  });

  final double value;
  final double max;
  final String semanticValue;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderThemeData(
        // Drop the default horizontal inset so the track ends line up with
        // the time labels under the bar.
        padding: EdgeInsets.zero,
        trackHeight: 4,
        trackShape: const RoundedRectSliderTrackShape(),
        activeTrackColor: OnArt.primary,
        inactiveTrackColor: OnArt.track,
        thumbColor: OnArt.primary,
        disabledActiveTrackColor: OnArt.track,
        disabledInactiveTrackColor: OnArt.track,
        disabledThumbColor: OnArt.tertiary,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayColor: OnArt.fill,
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      ),
      child: Slider(
        value: value.clamp(0.0, max),
        min: 0,
        max: max,
        onChanged: onChanged,
        onChangeStart: onChangeStart,
        onChangeEnd: onChangeEnd,
        semanticFormatterCallback: (_) => semanticValue,
      ),
    );
  }
}
