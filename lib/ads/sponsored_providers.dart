import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/storage_providers.dart';
import '../support/support_providers.dart';
import 'network_source.dart';
import 'sponsored.dart';

/// The house feed (ads/sponsored.json). Falls back to none when the
/// preferences are unavailable.
final sponsoredSourceProvider = Provider<SponsoredSource>((ref) {
  try {
    return JsonFeedSource(prefs: ref.watch(sharedPreferencesProvider));
  } catch (_) {
    return const NoSponsoredSource();
  }
});

/// House cards for the player. Read from the cache at once; a refresh runs
/// in the background when one is due (never at startup: this is read only
/// when Now Playing is built). Empty while the setting is off.
final sponsoredCardsProvider =
    NotifierProvider<SponsoredCardsNotifier, List<SponsoredCard>>(
      SponsoredCardsNotifier.new,
    );

class SponsoredCardsNotifier extends Notifier<List<SponsoredCard>> {
  @override
  List<SponsoredCard> build() {
    if (ref.watch(supporterProvider).active) return const [];
    final source = ref.watch(sponsoredSourceProvider);
    unawaited(_refresh(source));
    return source.cachedCards();
  }

  Future<void> _refresh(SponsoredSource source) async {
    final cards = await source.refresh();
    if (ref.mounted) state = cards;
  }
}

/// The Adivery native ad source. Off without keys.
final sponsoredNetworkProvider = Provider<NetworkSponsoredSource>(
  (ref) => NetworkSponsoredSource(client: AdiveryNativeClient()),
);

/// Picker with the per-session decisions and the daily and every-3-songs
/// counts.
final sponsoredPickerProvider = Provider<SponsoredPicker>((ref) {
  SharedPreferences? prefs;
  try {
    prefs = ref.watch(sharedPreferencesProvider);
  } catch (_) {}
  return SponsoredPicker(
    prefs: prefs,
    languageCode: PlatformDispatcher.instance.locale.languageCode,
  );
});

/// What the picker chooses from: the house cards, plus the network marker
/// when the network is configured. Empty for supporters, who see no ads, so
/// the Adivery SDK is never touched for them.
final sponsoredPoolProvider = Provider<List<SponsoredCard>>((ref) {
  if (ref.watch(supporterProvider).active) return const [];
  final house = ref.watch(sponsoredCardsProvider);
  final network = ref.watch(sponsoredNetworkProvider);
  return [...house, if (network.available) SponsoredCard.networkMarker];
});
