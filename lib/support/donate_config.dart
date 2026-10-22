import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';

/// Donation wallets file. Overridable with `--dart-define=DONATE_CONFIG_URL`.
const String kDonateConfigUrl = String.fromEnvironment(
  'DONATE_CONFIG_URL',
  defaultValue: 'https://raw.githubusercontent.com/russellzparadox/tg-music/main/support/donate.json',
);

/// Asset copy of the same file, used on first run and offline.
const String kDonateAssetPath = 'support/donate.json';

/// Coins the app offers. Anything else in the file is dropped.
const List<String> kDonateCoins = ['USDT', 'USDC'];

class DonateWallet {
  const DonateWallet({
    required this.coin,
    required this.network,
    required this.address,
    this.memo,
  });

  final String coin;

  /// Human name of the chain, e.g. "TRON (TRC20)". Shown in large text.
  final String network;
  final String address;

  /// Optional memo / tag the sender must include, e.g. for TON or XRP.
  final String? memo;

  /// Reads one wallet. Null for an unknown coin, an empty network, or an
  /// address with spaces or fewer than 10 characters.
  static DonateWallet? tryParse(Object? json) {
    if (json is! Map) return null;
    final coin = json['coin'];
    final network = json['network'];
    final address = json['address'];
    if (coin is! String || network is! String || address is! String) {
      return null;
    }
    final c = coin.trim().toUpperCase();
    final n = network.trim();
    final a = address.trim();
    if (!kDonateCoins.contains(c) || n.isEmpty) return null;
    if (a.length < 10 || a.contains(RegExp(r'\s'))) return null;
    final memo = json['memo'];
    return DonateWallet(
      coin: c,
      network: n,
      address: a,
      memo: memo is String && memo.trim().isNotEmpty ? memo.trim() : null,
    );
  }
}

/// Parses `{"version":1,"claimUrl":"...","wallets":[...]}` (claimUrl is
/// optional, see [parseDonateClaimUrl]). Null when the file is not a
/// version-1 config. Bad wallets are skipped one by one.
List<DonateWallet>? parseDonateConfig(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['version'] != 1) return null;
    final list = decoded['wallets'];
    if (list is! List) return null;
    return [for (final w in list) ?DonateWallet.tryParse(w)];
  } catch (_) {
    return null;
  }
}

/// The optional `claimUrl`: a web page where a donor pastes a transaction
/// hash and gets a supporter code. Empty unless it is a valid https URL.
String parseDonateClaimUrl(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['version'] != 1) return '';
    final url = decoded['claimUrl'];
    if (url is! String) return '';
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return '';
    return uri.toString();
  } catch (_) {
    return '';
  }
}

/// Fetches the wallets at most once every 24 hours, keeps the last good copy
/// in preferences, and never throws.
class JsonDonateSource {
  JsonDonateSource({
    required this.prefs,
    this.url = kDonateConfigUrl,
    http.Client? client,
    DateTime Function()? now,
    this.minInterval = const Duration(hours: 24),
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? http.Client(),
       _now = now ?? DateTime.now;

  static const String cacheKey = 'support.donate.cache';
  static const String checkedAtKey = 'support.donate.checkedAtMs';

  final SharedPreferences prefs;
  final String url;
  final http.Client _client;
  final DateTime Function() _now;
  final Duration minInterval;
  final Duration timeout;

  List<DonateWallet>? cached() {
    try {
      final raw = prefs.getString(cacheKey);
      return raw == null ? null : parseDonateConfig(raw);
    } catch (_) {
      return null;
    }
  }

  /// Wallets from the network when due, else the cache. Null when there is
  /// neither (the caller then tries the bundled asset).
  Future<List<DonateWallet>?> refresh() async {
    try {
      final nowMs = _now().millisecondsSinceEpoch;
      final checked = prefs.getInt(checkedAtKey);
      final due =
          checked == null ||
          nowMs < checked ||
          nowMs - checked >= minInterval.inMilliseconds;
      if (!due) return cached();
      await prefs.setInt(checkedAtKey, nowMs);
      final res = await _client
          .get(Uri.parse(url), headers: const {'Accept': 'application/json'})
          .timeout(timeout);
      if (res.statusCode != 200) {
        Diagnostics.log('support', 'donate config: HTTP ${res.statusCode}');
        return cached();
      }
      final raw = utf8.decode(res.bodyBytes, allowMalformed: true);
      final wallets = parseDonateConfig(raw);
      if (wallets == null) {
        Diagnostics.log('support', 'donate config rejected, kept cache');
        return cached();
      }
      await prefs.setString(cacheKey, raw);
      return wallets;
    } catch (e) {
      Diagnostics.log('support', 'donate config failed: ${e.runtimeType}');
      return cached();
    }
  }
}
