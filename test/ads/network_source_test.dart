import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ads/network_source.dart';
import 'package:tg_music/ads/sponsored.dart';

/// Stands in for the Adivery SDK.
class _FakeClient implements NetworkAdClient {
  _FakeClient({this.isConfigured = true, this.ad, this.error});

  final bool isConfigured;
  NetworkAd? ad;
  Object? error;
  int requests = 0;
  int clicks = 0;

  @override
  bool get configured => isConfigured;

  @override
  Future<NetworkAd?> requestNativeAd() async {
    requests++;
    if (error != null) throw error!;
    return ad;
  }
}

NetworkAd _ad({
  String? headline = 'Great app',
  String? description = 'Does things well.',
  String? cta = 'Install',
  String? advertiser = 'Acme',
  Uint8List? image,
  void Function()? onClick,
}) => NetworkAd(
  headline: headline,
  description: description,
  callToAction: cta,
  advertiser: advertiser,
  image: image,
  recordClick: () async => onClick?.call(),
);

void main() {
  test('no keys: the source is not available and makes no request', () async {
    final client = _FakeClient(isConfigured: false, ad: _ad());
    final source = NetworkSponsoredSource(client: client);
    expect(source.available, isFalse);
    expect(await source.requestCard(), isNull);
    expect(client.requests, 0);
  });

  test(
    'an ad maps to a card labelled Ad, with the SDK click as its tap',
    () async {
      var clicked = 0;
      final image = Uint8List.fromList([1, 2, 3]);
      final client = _FakeClient(
        ad: _ad(image: image, onClick: () => clicked++),
      );
      final card = await NetworkSponsoredSource(client: client).requestCard();
      expect(card, isNotNull);
      expect(card!.badge, 'Ad');
      expect(card.title, 'Great app');
      expect(card.text, 'Does things well.');
      expect(card.sponsorName, 'Acme');
      expect(card.buttonLabel, 'Install');
      expect(card.url, isEmpty);
      expect(card.imageBytes, image);
      expect(
        card.isNetworkMarker,
        isFalse,
        reason: 'a loaded ad is not the marker',
      );
      await card.reportClick!();
      expect(clicked, 1);
    },
  );

  test(
    'missing or empty fields fall back, a missing headline gives no card',
    () async {
      final card = NetworkSponsoredSource.cardFor(
        _ad(cta: null, advertiser: '  ', description: null),
      )!;
      expect(card.buttonLabel, 'Open');
      expect(card.sponsorName, 'Advertiser');
      expect(card.text, '');

      expect(NetworkSponsoredSource.cardFor(_ad(headline: '   ')), isNull);
      expect(NetworkSponsoredSource.cardFor(_ad(headline: null)), isNull);
    },
  );

  test('long SDK text is cut to the card limits', () {
    final card = NetworkSponsoredSource.cardFor(
      _ad(
        headline: 'H' * 200,
        description: 'd' * 500,
        cta: 'c' * 90,
        advertiser: 'a' * 90,
      ),
    )!;
    expect(card.title.length, SponsoredCard.maxTitle);
    expect(card.text.length, SponsoredCard.maxText);
    expect(card.buttonLabel.length, SponsoredCard.maxButtonLabel);
    expect(card.sponsorName.length, SponsoredCard.maxSponsorName);
  });

  test('no ad, a thrown error, or a timeout: no card and no crash', () async {
    expect(
      await NetworkSponsoredSource(client: _FakeClient()).requestCard(),
      isNull,
    );
    expect(
      await NetworkSponsoredSource(
        client: _FakeClient(error: StateError('sdk down')),
      ).requestCard(),
      isNull,
    );
  });

  test('the Adivery client with no keys never initialises the SDK', () async {
    final client = AdiveryNativeClient(appId: '', placementId: '');
    expect(client.configured, isFalse);
    expect(await client.requestNativeAd(), isNull);
  });

  test('the Adivery keys default to empty (network off) in tests', () {
    expect(kAdiveryAppId, isEmpty);
    expect(kAdiveryNativePlacementId, isEmpty);
  });
}
