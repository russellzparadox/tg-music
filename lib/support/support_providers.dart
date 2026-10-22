import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/diagnostics.dart';
import '../state/storage_providers.dart';
import 'donate_config.dart';
import 'supporter_code.dart';
import 'supporter_key.dart';

/// Whether this phone has a valid supporter code. Stored once a code checks
/// out; supporters never see ads.
class SupporterStatus {
  const SupporterStatus({required this.active, this.label});

  static const SupporterStatus none = SupporterStatus(active: false);

  final bool active;
  final String? label;
}

const String kSupporterCodeKey = 'support.code';
const String kSupporterLabelKey = 'support.label';

final supporterProvider = NotifierProvider<SupporterNotifier, SupporterStatus>(
  SupporterNotifier.new,
);

enum RedeemResult { accepted, invalid }

class SupporterNotifier extends Notifier<SupporterStatus> {
  @override
  SupporterStatus build() {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      final code = prefs.getString(kSupporterCodeKey);
      if (code == null || code.isEmpty) return SupporterStatus.none;
      return SupporterStatus(
        active: true,
        label: prefs.getString(kSupporterLabelKey),
      );
    } catch (_) {
      return SupporterStatus.none;
    }
  }

  /// Checks [raw] against the app's public key and keeps it when valid.
  Future<RedeemResult> redeem(String raw, {String? publicKey}) async {
    final payload = await SupporterCodes.verify(
      raw,
      publicKeyB64: publicKey ?? kSupporterPublicKey,
    );
    if (payload == null) return RedeemResult.invalid;
    state = SupporterStatus(active: true, label: payload.label);
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      await prefs.setString(kSupporterCodeKey, SupporterCodes.normalise(raw));
      if (payload.label != null) {
        await prefs.setString(kSupporterLabelKey, payload.label!);
      } else {
        await prefs.remove(kSupporterLabelKey);
      }
    } catch (e) {
      Diagnostics.log('support', 'could not save code: ${e.runtimeType}');
    }
    return RedeemResult.accepted;
  }
}

/// Donation wallets: the cache at once, else the bundled asset, then a
/// background refresh when due. Empty means the Support entry is hidden.
final donateWalletsProvider =
    NotifierProvider<DonateWalletsNotifier, List<DonateWallet>>(
      DonateWalletsNotifier.new,
    );

class DonateWalletsNotifier extends Notifier<List<DonateWallet>> {
  @override
  List<DonateWallet> build() {
    final source = _source();
    final cached = source?.cached() ?? const <DonateWallet>[];
    unawaited(_load(source, cached.isEmpty));
    return cached;
  }

  JsonDonateSource? _source() {
    try {
      return JsonDonateSource(prefs: ref.read(sharedPreferencesProvider));
    } catch (_) {
      return null;
    }
  }

  Future<void> _load(JsonDonateSource? source, bool needAsset) async {
    if (needAsset) {
      try {
        final raw = await rootBundle.loadString(kDonateAssetPath);
        final wallets = parseDonateConfig(raw) ?? const <DonateWallet>[];
        if (ref.mounted && state.isEmpty) state = wallets;
      } catch (e) {
        Diagnostics.log('support', 'bundled wallets: ${e.runtimeType}');
      }
    }
    if (source == null) return;
    final fresh = await source.refresh();
    if (ref.mounted && fresh != null && fresh.isNotEmpty) state = fresh;
  }
}

/// The "get your code" page from the donate config (empty when none). Read
/// from the cached copy, else the bundled asset; reloads when the wallets
/// refresh, since that also refreshes the cache.
final donateClaimUrlProvider = NotifierProvider<DonateClaimUrlNotifier, String>(
  DonateClaimUrlNotifier.new,
);

class DonateClaimUrlNotifier extends Notifier<String> {
  @override
  String build() {
    ref.watch(donateWalletsProvider);
    try {
      final raw = ref
          .read(sharedPreferencesProvider)
          .getString(JsonDonateSource.cacheKey);
      if (raw != null) {
        final url = parseDonateClaimUrl(raw);
        if (url.isNotEmpty) return url;
      }
    } catch (_) {}
    unawaited(_loadAsset());
    return '';
  }

  Future<void> _loadAsset() async {
    try {
      final raw = await rootBundle.loadString(kDonateAssetPath);
      final url = parseDonateClaimUrl(raw);
      if (ref.mounted && state.isEmpty) state = url;
    } catch (e) {
      Diagnostics.log('support', 'bundled claim url: ${e.runtimeType}');
    }
  }
}
