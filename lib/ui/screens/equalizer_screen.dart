import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/audio_effects.dart';
import '../../state/effects_providers.dart';
import '../widgets/expressive_loader.dart';

/// Equalizer controls (feature D): enable switch, presets, one slider per
/// hardware band, and a loudness boost. Slider moves are applied live, at most
/// every 50 ms, and saved once the finger lifts.
class EqualizerScreen extends ConsumerStatefulWidget {
  const EqualizerScreen({super.key});

  @override
  ConsumerState<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends ConsumerState<EqualizerScreen> {
  static const _liveInterval = Duration(milliseconds: 50);

  /// Latest settings shown on screen, before the band count is resolved.
  late EqSettings _draft;
  Timer? _liveTimer;
  EqSettings? _pendingLive;

  @override
  void initState() {
    super.initState();
    _draft = ref.read(audioEffectsProvider).settings;
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    super.dispose();
  }

  /// The settings for a device with [bandCount] bands, as the sliders show them.
  EqSettings _current(int bandCount) => _draft.resolvedFor(bandCount);

  /// Live preview while a slider moves. Throttled so the platform is not
  /// flooded with one call per pointer event.
  void _preview(EqSettings next) {
    setState(() => _draft = next);
    _pendingLive = next;
    _liveTimer ??= Timer(_liveInterval, _flushPreview);
  }

  void _flushPreview() {
    _liveTimer = null;
    final next = _pendingLive;
    _pendingLive = null;
    if (next == null) return;
    unawaited(ref.read(audioEffectsProvider).apply(next));
  }

  /// A finished change: apply it, save it, and drop any pending preview.
  void _commit(EqSettings next) {
    setState(() => _draft = next);
    _liveTimer?.cancel();
    _liveTimer = null;
    _pendingLive = null;
    unawaited(ref.read(audioEffectsProvider).update(next));
  }

  @override
  Widget build(BuildContext context) {
    final bandsAsync = ref.watch(eqBandsProvider);
    final bands = bandsAsync.asData?.value;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Equalizer'),
        actions: [
          if (bands != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Switch(
                value: _draft.enabled,
                onChanged: (v) {
                  _commit(_current(bands.centerHz.length).copyWith(enabled: v));
                },
              ),
            ),
        ],
      ),
      body: bandsAsync.when(
        loading: () => const Center(child: ExpressiveLoader()),
        error: (_, _) =>
            const _Notice(message: "Equalizer isn't available on this device"),
        data: (bands) {
          if (bands == null) {
            final pending = ref.read(audioEffectsProvider).bandsPending;
            return _Notice(
              message: pending
                  ? 'Play a song to set up the equalizer'
                  : "Equalizer isn't available on this device",
            );
          }
          return _controls(bands);
        },
      ),
    );
  }

  Widget _controls(EqBands bands) {
    final n = bands.centerHz.length;
    final s = _current(n);
    final theme = Theme.of(context);
    final helper = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final preset in eqPresets)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: SizedBox(
                    height: 48,
                    child: Center(
                      child: ChoiceChip(
                        label: Text(preset.label),
                        selected: s.preset == preset.id,
                        onSelected: (_) => _commit(s.withPreset(preset.id, n)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (!s.enabled)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Turn the equalizer on to adjust', style: helper),
          ),
        Opacity(opacity: s.enabled ? 1 : 0.38, child: _bandRow(bands, s)),
        const SizedBox(height: 24),
        Text('Loudness boost', style: theme.textTheme.titleMedium),
        Opacity(
          opacity: s.enabled ? 1 : 0.38,
          child: Row(
            children: [
              Expanded(
                child: Slider(
                  min: 0,
                  max: 10,
                  value: s.loudnessDb.clamp(0, 10).toDouble(),
                  semanticFormatterCallback: (v) => '${v.round()} decibels',
                  onChanged: s.enabled
                      ? (v) => _preview(_current(n).copyWith(loudnessDb: v))
                      : null,
                  onChangeEnd: s.enabled
                      ? (v) => _commit(_current(n).copyWith(loudnessDb: v))
                      : null,
                ),
              ),
              SizedBox(
                width: 56,
                child: Text(
                  '${s.loudnessDb.round()} dB',
                  textAlign: TextAlign.end,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
        Text(
          'Makes quiet music louder. High values can distort.',
          style: helper,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            onPressed: () => _commit(_current(n).reset(n)),
            child: const Text('Reset'),
          ),
        ),
      ],
    );
  }

  /// One vertical slider per band. Each column is 56 dp wide; when the bands
  /// do not fit the screen the row scrolls sideways instead of squeezing.
  Widget _bandRow(EqBands bands, EqSettings s) {
    final n = bands.centerHz.length;
    return LayoutBuilder(
      builder: (context, constraints) {
        const minColumn = 56.0;
        final fits = constraints.maxWidth / n >= minColumn;
        final width = fits ? constraints.maxWidth / n : minColumn;
        final row = Row(
          children: [
            for (var i = 0; i < n; i++)
              SizedBox(width: width, child: _bandColumn(bands, s, i)),
          ],
        );
        return fits
            ? row
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: row,
              );
      },
    );
  }

  Widget _bandColumn(EqBands bands, EqSettings s, int i) {
    final n = bands.centerHz.length;
    final hz = bands.centerHz[i];
    final gain = s.bandGains[i];
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _formatGain(gain),
          style: theme.textTheme.labelLarge?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        SizedBox(
          height: 220,
          width: 48,
          // Rotating a horizontal slider makes it vertical; the 220 dp inner
          // width becomes the column height.
          child: RotatedBox(
            quarterTurns: 3,
            child: SizedBox(
              width: 220,
              child: Slider(
                value: gain.clamp(bands.minDb, bands.maxDb).toDouble(),
                min: bands.minDb,
                max: bands.maxDb,
                semanticFormatterCallback: (v) =>
                    '${_spokenHz(hz)} hertz, ${_formatGain(v)} decibels',
                onChanged: s.enabled
                    ? (v) => _preview(_current(n).withBandGain(i, v))
                    : null,
                onChangeEnd: s.enabled
                    ? (v) => _commit(_current(n).withBandGain(i, v))
                    : null,
              ),
            ),
          ),
        ),
        Text(
          formatBandLabel(hz),
          textAlign: TextAlign.center,
          style: theme.textTheme.labelMedium,
        ),
      ],
    );
  }

  static String _formatGain(double db) {
    final rounded = db.round();
    return rounded > 0 ? '+$rounded' : '$rounded';
  }

  /// "60", "1 kilo", "14 kilo": read aloud before "hertz".
  static String _spokenHz(double hz) {
    if (hz < 1000) return '${hz.round()}';
    final khz = hz / 1000;
    return '${khz == khz.roundToDouble() ? khz.round() : khz.toStringAsFixed(1)} kilo';
  }
}

/// Empty and unsupported state: 48 dp icon, one sentence, no action.
class _Notice extends StatelessWidget {
  const _Notice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.graphic_eq,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}
