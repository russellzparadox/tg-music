import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show MemoryImage;
import 'package:flutter/widgets.dart' show Image;

import 'package:adivery/adivery_ads.dart' as adivery;
import 'package:adivery/adivery.dart' as adivery_sdk;

import '../core/diagnostics.dart';
import 'sponsored.dart';

/// Adivery app id, from `--dart-define=ADIVERY_APP_ID=...` (a GitHub secret in
/// the release workflow). Empty means the network is off.
const String kAdiveryAppId = String.fromEnvironment('ADIVERY_APP_ID');

/// Native placement id, from `--dart-define=ADIVERY_NATIVE_PLACEMENT_ID=...`.
const String kAdiveryNativePlacementId = String.fromEnvironment(
  'ADIVERY_NATIVE_PLACEMENT_ID',
);

/// One native ad as the SDK returned it.
class NetworkAd {
  const NetworkAd({
    required this.headline,
    this.description,
    this.callToAction,
    this.advertiser,
    this.icon,
    this.image,
    required this.recordClick,
  });

  final String? headline;
  final String? description;
  final String? callToAction;
  final String? advertiser;
  final Uint8List? icon;
  final Uint8List? image;

  /// Reports the tap to the SDK, which opens the advertiser's page.
  final Future<void> Function() recordClick;
}

/// Asks an ad SDK for one native ad. The app only talks to this, so tests use
/// a fake and another network can be added later.
abstract class NetworkAdClient {
  /// True when the keys are set. False keeps the network off entirely.
  bool get configured;

  /// Loads one native ad. Null when none is available. May throw.
  Future<NetworkAd?> requestNativeAd();
}

/// Adivery native ads through the `adivery` Flutter plugin.
///
/// The SDK is initialised on the first request only, never at startup. An
/// impression is recorded by the SDK when the ad loads, so requests are made
/// only when the picker has decided that a card is shown now.
class AdiveryNativeClient implements NetworkAdClient {
  AdiveryNativeClient({
    this.appId = kAdiveryAppId,
    this.placementId = kAdiveryNativePlacementId,
    this.loadTimeout = const Duration(seconds: 10),
  });

  final String appId;
  final String placementId;
  final Duration loadTimeout;

  bool _initialised = false;

  @override
  bool get configured => appId.isNotEmpty && placementId.isNotEmpty;

  @override
  Future<NetworkAd?> requestNativeAd() async {
    if (!configured) return null;
    if (!_initialised) {
      adivery_sdk.AdiveryPlugin.initialize(appId);
      _initialised = true;
    }
    final done = Completer<NetworkAd?>();
    late final adivery.NativeAd ad;
    ad = adivery.NativeAd(
      placementId,
      onAdLoaded: () {
        if (done.isCompleted) return;
        done.complete(
          NetworkAd(
            headline: ad.headline,
            description: ad.description,
            callToAction: ad.callToAction,
            advertiser: ad.advertiser,
            icon: _bytesOf(ad.icon),
            image: _bytesOf(ad.image),
            recordClick: () async => ad.recordClick(),
          ),
        );
      },
      onError: (reason) {
        if (!done.isCompleted) {
          Diagnostics.log('ads', 'network ad failed to load');
          done.complete(null);
        }
      },
    );
    ad.loadAd();
    return done.future.timeout(loadTimeout, onTimeout: () => null);
  }

  /// The plugin builds its images with `Image.memory`, so the bytes sit in a
  /// [MemoryImage]. Null for anything else.
  static Uint8List? _bytesOf(Image? image) {
    final provider = image?.image;
    return provider is MemoryImage ? provider.bytes : null;
  }
}

/// Turns a network ad into a card, with the same caps and slot as house cards.
class NetworkSponsoredSource {
  NetworkSponsoredSource({required this.client});

  final NetworkAdClient client;

  /// Keys are set. The picker only offers the network when this is true.
  bool get available => client.configured;

  /// One ad as a card, or null. Never throws; failures are logged.
  Future<SponsoredCard?> requestCard() async {
    if (!available) return null;
    try {
      final ad = await client.requestNativeAd();
      if (ad == null) return null;
      return cardFor(ad);
    } catch (e) {
      Diagnostics.log('ads', 'network ad request failed: ${e.runtimeType}');
      return null;
    }
  }

  /// Maps the SDK's fields to a card. Null when there is no headline, since a
  /// card without a title is not shown.
  static SponsoredCard? cardFor(NetworkAd ad) {
    final headline = ad.headline?.trim() ?? '';
    if (headline.isEmpty) return null;
    String clip(String? s, int max) {
      final t = (s ?? '').trim();
      return t.length <= max ? t : '${t.substring(0, max - 1).trimRight()}…';
    }

    final cta = clip(ad.callToAction, SponsoredCard.maxButtonLabel);
    return SponsoredCard(
      id: 'network-ad',
      title: clip(headline, SponsoredCard.maxTitle),
      text: clip(ad.description, SponsoredCard.maxText),
      buttonLabel: cta.isEmpty ? 'Open' : cta,
      url: '',
      sponsorName: clip(ad.advertiser, SponsoredCard.maxSponsorName).isEmpty
          ? 'Advertiser'
          : clip(ad.advertiser, SponsoredCard.maxSponsorName),
      badge: 'Ad',
      kind: SponsoredKind.network,
      imageBytes: ad.image ?? ad.icon,
      reportClick: ad.recordClick,
    );
  }
}
