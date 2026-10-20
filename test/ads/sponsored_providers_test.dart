import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/ads/network_source.dart';
import 'package:tg_music/ads/sponsored.dart';
import 'package:tg_music/ads/sponsored_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/support/support_providers.dart';

SponsoredCard _house(String id) => SponsoredCard.tryParse({
  'id': id,
  'title': 'T',
  'text': 'B',
  'sponsorName': 'S',
  'url': 'https://example.com/$id',
})!;

class _FakeSource implements SponsoredSource {
  _FakeSource(this.cards);
  final List<SponsoredCard> cards;
  int refreshes = 0;

  @override
  List<SponsoredCard> cachedCards() => cards;

  @override
  Future<List<SponsoredCard>> refresh() async {
    refreshes++;
    return cards;
  }
}

class _FakeNetwork implements NetworkAdClient {
  _FakeNetwork(this.configured);
  @override
  final bool configured;

  @override
  Future<NetworkAd?> requestNativeAd() async => null;
}

Future<ProviderContainer> _container({
  required SponsoredSource source,
  required bool networkConfigured,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(sp),
      sponsoredSourceProvider.overrideWithValue(source),
      sponsoredNetworkProvider.overrideWith(
        (ref) =>
            NetworkSponsoredSource(client: _FakeNetwork(networkConfigured)),
      ),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {

  test(
    'house cards reach the pool; the network marker only with keys',
    () async {
      final house = [_house('a'), _house('b')];
      final noKeys = await _container(
        source: _FakeSource(house),
        networkConfigured: false,
      );
      expect(noKeys.read(sponsoredPoolProvider).map((c) => c.id), ['a', 'b']);

      final keys = await _container(
        source: _FakeSource(house),
        networkConfigured: true,
      );
      expect(keys.read(sponsoredPoolProvider).map((c) => c.id), [
        'a',
        'b',
        SponsoredCard.networkMarkerId,
      ]);
    },
  );

  test('the network alone can fill the pool', () async {
    final c = await _container(
      source: _FakeSource([]),
      networkConfigured: true,
    );
    expect(c.read(sponsoredPoolProvider).map((c) => c.id), [
      SponsoredCard.networkMarkerId,
    ]);
  });


  test('a supporter sees no ads: empty pool, no house refresh', () async {
    final source = _FakeSource([_house('a')]);
    final c = await _container(
      source: source,
      networkConfigured: true,
      prefs: {kSupporterCodeKey: 'TGM1-X'},
    );
    c.listen(sponsoredCardsProvider, (_, _) {});
    c.listen(sponsoredPoolProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(c.read(sponsoredPoolProvider), isEmpty);
    expect(c.read(sponsoredCardsProvider), isEmpty);
    expect(source.refreshes, 0);
  });

  test('the house cards load in the background and update the state', () async {
    final source = _FakeSource([_house('a')]);
    final c = await _container(source: source, networkConfigured: false);
    c.listen(sponsoredCardsProvider, (_, _) {});
    expect(c.read(sponsoredCardsProvider), hasLength(1));
    await Future<void>.delayed(Duration.zero);
    expect(source.refreshes, 1);
    expect(c.read(sponsoredCardsProvider).map((x) => x.id), ['a']);
  });

}
