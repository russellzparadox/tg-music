import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/playback_tuning.dart';
import '../../state/tuning_providers.dart';
import '../theme/apple_style.dart';
import 'player/apple_player.dart';
import '../util/format.dart';

/// Speed, pitch, skip silence and normalization for the player.
Future<void> showPlaybackTuningSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: !context.isApple,
    isScrollControlled: true,
    useSafeArea: true,
    // Apple style: a Liquid Glass panel over the art background.
    backgroundColor: context.isApple ? Colors.transparent : null,
    builder: (ctx) => ctx.isApple
        ? const AppleGlassSheet(child: PlaybackTuningSheet())
        : const PlaybackTuningSheet(),
  );
}

/// Speed presets shown as chips under the speed slider.
const List<double> speedPresets = [0.75, 1.0, 1.25, 1.5, 2.0];

/// `1.25×` style label with two decimals.
String rateLabel(double v) => '${v.toStringAsFixed(2)}×';

/// Chip label: `1×`, `1.5×`, `0.75×` (no trailing zeros).
String presetLabel(double v) {
  var s = v.toStringAsFixed(2);
  s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '$s×';
}

/// Semitone equivalent of a pitch ratio, e.g. "+2.0 semitones".
String semitoneLabel(double ratio) {
  final semis = 12 * math.log(ratio) / math.ln2;
  final rounded = double.parse(semis.toStringAsFixed(1));
  if (rounded == 0) return '0.0 semitones';
  final sign = rounded > 0 ? '+' : '';
  return '$sign${rounded.toStringAsFixed(1)} semitones';
}

/// The sheet body. Renders defaults (and does nothing) when no
/// [PlaybackTuning] is provided, so it still builds in tests.
class PlaybackTuningSheet extends ConsumerStatefulWidget {
  const PlaybackTuningSheet({super.key});

  @override
  ConsumerState<PlaybackTuningSheet> createState() =>
      _PlaybackTuningSheetState();
}

class _PlaybackTuningSheetState extends ConsumerState<PlaybackTuningSheet> {
  /// Values while a slider drags; null when not dragging.
  double? _dragSpeed;
  double? _dragPitch;

  /// Live-apply throttle (100 ms) for slider drags.
  DateTime _lastPreview = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _trailing;

  PlaybackTuning? get _tuning {
    try {
      return ref.read(playbackTuningProvider);
    } catch (_) {
      return null;
    }
  }

  TuningSettings get _current {
    // The instance is the source of truth; the stream may lag one frame.
    return _tuning?.settings ??
        ref.read(tuningSettingsProvider).value ??
        TuningSettings.defaults;
  }

  @override
  void dispose() {
    _trailing?.cancel();
    super.dispose();
  }

  void _preview({double? speed, double? pitch}) {
    final tuning = _tuning;
    if (tuning == null) return;
    _trailing?.cancel();
    final now = DateTime.now();
    final since = now.difference(_lastPreview);
    const gap = Duration(milliseconds: 100);
    if (since >= gap) {
      _lastPreview = now;
      unawaited(tuning.preview(speed: speed, pitch: pitch));
    } else {
      _trailing = Timer(gap - since, () {
        _lastPreview = DateTime.now();
        unawaited(tuning.preview(speed: speed, pitch: pitch));
      });
    }
  }

  Future<void> _update(TuningSettings s) async {
    _trailing?.cancel();
    await _tuning?.update(s);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final colors = theme.colorScheme;
    final settings =
        ref.watch(tuningSettingsProvider).value ??
        _tuning?.settings ??
        TuningSettings.defaults;
    final speed = _dragSpeed ?? settings.speed;
    final pitch = _dragPitch ?? settings.pitch;
    final apple = context.isApple;
    final valueStyle = (apple ? text.headlineMedium : text.displaySmall)
        ?.copyWith(fontFeatures: tabularFigures);
    final helperStyle = text.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Playback tuning',
            style: apple ? text.headlineSmall : text.titleLarge,
          ),
          const SizedBox(height: 24),
          // ---- speed ----
          Text('Speed', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(rateLabel(speed), style: valueStyle),
          Slider(
            min: TuningSettings.minRate,
            max: TuningSettings.maxRate,
            divisions: 30,
            value: speed,
            label: rateLabel(speed),
            semanticFormatterCallback: (v) =>
                'Speed, ${v.toStringAsFixed(2)} times',
            onChanged: (v) {
              setState(() => _dragSpeed = v);
              _preview(speed: v);
            },
            onChangeEnd: (v) async {
              await _update(_current.copyWith(speed: v));
              if (mounted) setState(() => _dragSpeed = null);
            },
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final p in speedPresets)
                ChoiceChip(
                  label: Text(presetLabel(p)),
                  selected: (speed - p).abs() < 0.001,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: (_) => _update(_current.copyWith(speed: p)),
                ),
            ],
          ),
          const SizedBox(height: 24),
          // ---- pitch ----
          Text('Pitch', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(rateLabel(pitch), style: valueStyle),
          Text(semitoneLabel(pitch), style: helperStyle),
          Slider(
            min: TuningSettings.minRate,
            max: TuningSettings.maxRate,
            divisions: 30,
            value: pitch,
            label: rateLabel(pitch),
            semanticFormatterCallback: (v) =>
                'Pitch, ${v.toStringAsFixed(2)} times',
            onChanged: (v) {
              setState(() => _dragPitch = v);
              _preview(pitch: v);
            },
            onChangeEnd: (v) async {
              await _update(_current.copyWith(pitch: v));
              if (mounted) setState(() => _dragPitch = null);
            },
          ),
          const SizedBox(height: 8),
          if (apple)
            AppleGroup(
              children: [
                SwitchListTile(
                  contentPadding: apple
                      ? const EdgeInsets.symmetric(horizontal: 16)
                      : EdgeInsets.zero,
                  title: const Text('Skip silence'),
                  subtitle: const Text('Skips quiet gaps in songs and speech'),
                  value: settings.skipSilence,
                  onChanged: (on) =>
                      _update(_current.copyWith(skipSilence: on)),
                ),
                SwitchListTile(
                  contentPadding: apple
                      ? const EdgeInsets.symmetric(horizontal: 16)
                      : EdgeInsets.zero,
                  title: const Text('Normalize volume'),
                  subtitle: const Text(
                    'Evens out loud and quiet songs when files carry ReplayGain '
                    'tags. Other songs play unchanged.',
                  ),
                  value: settings.normalize,
                  onChanged: (on) => _update(_current.copyWith(normalize: on)),
                ),
              ],
            )
          else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Skip silence'),
              subtitle: const Text('Skips quiet gaps in songs and speech'),
              value: settings.skipSilence,
              onChanged: (on) => _update(_current.copyWith(skipSilence: on)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Normalize volume'),
              subtitle: const Text(
                'Evens out loud and quiet songs when files carry ReplayGain '
                'tags. Other songs play unchanged.',
              ),
              value: settings.normalize,
              onChanged: (on) => _update(_current.copyWith(normalize: on)),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed:
                  settings.isDefault && _dragSpeed == null && _dragPitch == null
                  ? null
                  : () {
                      setState(() {
                        _dragSpeed = null;
                        _dragPitch = null;
                      });
                      _tuning?.reset();
                    },
              child: const Text('Reset'),
            ),
          ),
        ],
      ),
    );
  }
}
