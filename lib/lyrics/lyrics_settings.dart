import 'package:shared_preferences/shared_preferences.dart';

import 'lyrics_provider.dart';

/// Which lyrics providers to ask, in what order, and whether a synced result
/// further down beats a plain one found earlier. Immutable value.
class LyricsSettings {
  const LyricsSettings({
    required this.order,
    this.disabled = const {},
    this.preferSynced = true,
  });

  /// Every known provider id, in the user's order.
  final List<String> order;

  /// Ids switched off.
  final Set<String> disabled;

  final bool preferSynced;

  static const String orderKey = 'lyrics_provider_order';
  static const String disabledKey = 'lyrics_providers_disabled';
  static const String preferSyncedKey = 'lyrics_prefer_synced';

  /// LRCLIB, NetEase, QQ Music, lyrics.ovh; all on; prefer synced.
  static final LyricsSettings defaults = LyricsSettings(
    order: [for (final p in LyricsProviderInfo.all) p.id],
  );

  /// Ids to ask, in order.
  List<String> get enabledIds => [
        for (final id in order)
          if (!disabled.contains(id)) id,
      ];

  bool isEnabled(String id) => !disabled.contains(id);

  LyricsSettings copyWith({
    List<String>? order,
    Set<String>? disabled,
    bool? preferSynced,
  }) =>
      LyricsSettings(
        order: order ?? this.order,
        disabled: disabled ?? this.disabled,
        preferSynced: preferSynced ?? this.preferSynced,
      );

  /// Drops unknown and repeated ids and appends known ids that are missing
  /// (a provider added by a later version shows up on, at the end).
  static List<String> normalizeOrder(Iterable<String> saved) {
    final known = {for (final p in LyricsProviderInfo.all) p.id};
    final out = <String>[];
    for (final id in saved) {
      if (known.contains(id) && !out.contains(id)) out.add(id);
    }
    for (final p in LyricsProviderInfo.all) {
      if (!out.contains(p.id)) out.add(p.id);
    }
    return out;
  }

  /// Reads the saved settings; anything missing or unreadable is the default.
  static LyricsSettings load(SharedPreferences prefs) {
    try {
      final order = prefs.getStringList(orderKey);
      final off = prefs.getStringList(disabledKey);
      return LyricsSettings(
        order: normalizeOrder(order ?? defaults.order),
        disabled: {...?off}..removeWhere((id) => LyricsProviderInfo.byId(id) == null),
        preferSynced: prefs.getBool(preferSyncedKey) ?? true,
      );
    } catch (_) {
      return defaults;
    }
  }

  Future<void> save(SharedPreferences prefs) async {
    await prefs.setStringList(orderKey, order);
    await prefs.setStringList(disabledKey, disabled.toList()..sort());
    await prefs.setBool(preferSyncedKey, preferSynced);
  }
}
