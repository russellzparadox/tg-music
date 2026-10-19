import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/appearance_providers.dart';
import '../../../state/storage_providers.dart';

const String beatAnimationPrefKey = 'beat_animation';

/// "Beat animation" setting (default on): the player moves with the beat.
final beatAnimationProvider = NotifierProvider<BeatAnimationNotifier, bool>(
  BeatAnimationNotifier.new,
);

class BeatAnimationNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref
              .read(sharedPreferencesProvider)
              .getBool(beatAnimationPrefKey) ??
          true;
    } catch (_) {
      return true;
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setBool(beatAnimationPrefKey, on);
    } catch (_) {}
  }
}

/// The beat effect runs: the setting is on and Effects is not Off.
final beatEffectOnProvider = Provider<bool>(
  (ref) =>
      ref.watch(beatAnimationProvider) &&
      ref.watch(effectsLevelProvider) != EffectsLevel.off,
);

/// The Appearance settings row. Greyed out while Effects is Off, which forces
/// the effect off.
class BeatAnimationTile extends ConsumerWidget {
  const BeatAnimationTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(beatAnimationProvider);
    final effectsOff = ref.watch(effectsLevelProvider) == EffectsLevel.off;
    return SwitchListTile(
      secondary: const Icon(Icons.graphic_eq_rounded),
      title: const Text('Beat animation'),
      subtitle: Text(
        effectsOff
            ? 'Off while Effects is Off'
            : 'Move the player with the beat of the music',
      ),
      value: on && !effectsOff,
      onChanged: effectsOff
          ? null
          : (v) => ref.read(beatAnimationProvider.notifier).set(v),
    );
  }
}
