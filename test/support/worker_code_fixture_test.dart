import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/support/supporter_code.dart';

// Fixture produced by cloudflare/src/code.js (the Worker's signing code) with
// the throwaway seed of 32 bytes of 0x07. Not a real key.
const _fixture =
    'TGM1-PMRHMIR2GEWCE2LEEI5CEQKHIZBDENKCJNJDMNRVIFKFEUJCFQRGS43TOVSWIQLUEI5DCNZQGAYDAMBQGAYDAMBQPU-ZBEJLLAAS34IODX2G4MTIQ4BRZTNXB5HR7SW7P7ZX5N2YCANEIB2AQP2QC73PCQZUW27432ZPECISN5QGHLZPA2CHPIGTA54EOIK6AQ';

void main() {
  final seed = List<int>.filled(32, 7);

  test('a code signed by the Worker algorithm verifies in the app', () async {
    final pub = await SupporterCodes.publicKeyFor(seed);
    final payload = await SupporterCodes.verify(_fixture, publicKeyB64: pub);
    expect(payload, isNotNull);
    expect(payload!.id, 'AGFB25BKR665ATRQ');
    expect(payload.issuedAt.millisecondsSinceEpoch, 1700000000000);
    expect(payload.label, isNull);
  });

  test(
    'the app produces the identical code (Ed25519 is deterministic)',
    () async {
      final payload = SupporterPayload(
        id: 'AGFB25BKR665ATRQ',
        issuedAt: DateTime.fromMillisecondsSinceEpoch(
          1700000000000,
          isUtc: true,
        ),
      );
      expect(await SupporterCodes.create(payload, seed), _fixture);
    },
  );
}
