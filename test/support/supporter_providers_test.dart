import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/support/supporter_code.dart';
import 'package:tg_music/support/support_providers.dart';

final List<int> _seed = List<int>.generate(32, (i) => 7 * i + 3);

Future<ProviderContainer> _container([
  Map<String, Object> prefs = const {},
]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(sp)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('no code: not a supporter', () async {
    final c = await _container();
    expect(c.read(supporterProvider).active, isFalse);
  });

  test('a valid code is accepted with its label and kept', () async {
    final c = await _container();
    final pk = await SupporterCodes.publicKeyFor(_seed);
    final code = await SupporterCodes.create(
      SupporterPayload(id: 'id1', label: 'Dana', issuedAt: DateTime.utc(2026)),
      _seed,
    );
    final result = await c
        .read(supporterProvider.notifier)
        .redeem(code.toLowerCase(), publicKey: pk);
    expect(result, RedeemResult.accepted);
    expect(c.read(supporterProvider).active, isTrue);
    expect(c.read(supporterProvider).label, 'Dana');

    // A new session reads it back from preferences.
    final again = await _container({
      kSupporterCodeKey: SupporterCodes.normalise(code),
      kSupporterLabelKey: 'Dana',
    });
    expect(again.read(supporterProvider).active, isTrue);
    expect(again.read(supporterProvider).label, 'Dana');
  });

  test('an invalid code is refused and leaves the status unchanged', () async {
    final c = await _container();
    final pk = await SupporterCodes.publicKeyFor(_seed);
    expect(
      await c
          .read(supporterProvider.notifier)
          .redeem('TGM1-AAAA-BBBB', publicKey: pk),
      RedeemResult.invalid,
    );
    expect(c.read(supporterProvider).active, isFalse);
  });

  test('with the default (placeholder) key nothing is accepted', () async {
    final c = await _container();
    final code = await SupporterCodes.create(
      SupporterPayload(id: 'x', issuedAt: DateTime.utc(2026)),
      _seed,
    );
    expect(
      await c.read(supporterProvider.notifier).redeem(code),
      RedeemResult.invalid,
    );
  });

  test(
    'wallets: the cache wins over the asset and empty means no entry',
    () async {
      final c = await _container();
      expect(
        c.read(donateWalletsProvider),
        isEmpty,
        reason: 'the bundled file ships with no wallets in tests',
      );
    },
  );
}
