import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/support/donate_config.dart';

const String kOwnerAddress = '0x3677eBE35E671BF23A4c7dFA4995D7Be7B55e078';

String _file(List<Object> wallets) =>
    jsonEncode({'version': 1, 'wallets': wallets});

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
}

void main() {
  claimUrlTests();
  test(
    'the bundled config contains exactly the owner address on both networks',
    () {
      final raw = File('support/donate.json').readAsStringSync();
      final wallets = parseDonateConfig(raw);
      expect(wallets, isNotNull);
      expect(wallets!.length, 4);
      final byNet = {
        for (final w in wallets) '${w.coin} ${w.network}': w.address,
      };
      expect(byNet, {
        'USDT BNB Smart Chain (BEP20)': kOwnerAddress,
        'USDC BNB Smart Chain (BEP20)': kOwnerAddress,
        'USDT Ethereum (ERC20)': kOwnerAddress,
        'USDC Ethereum (ERC20)': kOwnerAddress,
      });
    },
  );

  test(
    'a wallet with an unknown coin, no network or a bad address is skipped',
    () {
      final wallets = parseDonateConfig(
        _file([
          {'coin': 'BTC', 'network': 'Bitcoin', 'address': 'bc1qxxxxxxxxxxxxx'},
          {'coin': 'USDT', 'network': '', 'address': 'T1234567890abcdef'},
          {
            'coin': 'USDT',
            'network': 'TRON (TRC20)',
            'address': 'has spaces in it',
          },
          {
            'coin': 'usdt',
            'network': 'TRON (TRC20)',
            'address': 'TXYZabcdef123456',
            'memo': ' ',
          },
          {
            'coin': 'USDC',
            'network': 'Solana',
            'address': 'So11111111111111111',
          },
        ]),
      )!;
      expect(wallets.map((w) => '${w.coin} ${w.network}'), [
        'USDT TRON (TRC20)',
        'USDC Solana',
      ]);
      expect(wallets.first.memo, isNull, reason: 'a blank memo is dropped');
    },
  );

  test('a file that is not version 1 or not a list is rejected', () {
    expect(parseDonateConfig('{"version":2,"wallets":[]}'), isNull);
    expect(parseDonateConfig('{"wallets":[]}'), isNull);
    expect(parseDonateConfig('{"version":1,"wallets":"x"}'), isNull);
    expect(parseDonateConfig('nope'), isNull);
  });

  test('an empty list is valid and means no wallets (entry hidden)', () {
    expect(parseDonateConfig('{"version":1,"wallets":[]}'), isEmpty);
  });

  test('the source caches the file and refreshes at most once a day', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final clock = _Clock(DateTime(2026, 1, 1, 8));
    final source = JsonDonateSource(
      prefs: prefs,
      now: clock.call,
      client: MockClient((req) async {
        calls++;
        return http.Response(
          _file([
            {
              'coin': 'USDT',
              'network': 'TRON (TRC20)',
              'address': 'TXYZabcdef123456',
            },
          ]),
          200,
        );
      }),
    );
    final first = await source.refresh();
    expect(first, hasLength(1));
    clock.now = DateTime(2026, 1, 1, 20);
    await source.refresh();
    expect(calls, 1, reason: 'under 24 hours: no new request');
    clock.now = DateTime(2026, 1, 2, 8);
    await source.refresh();
    expect(calls, 2);
    expect(source.cached(), hasLength(1));
  });

  test('offline: the cache is used and a failure never throws', () async {
    SharedPreferences.setMockInitialValues({
      JsonDonateSource.cacheKey: _file([
        {'coin': 'USDC', 'network': 'Base', 'address': '0xabcdef1234567890'},
      ]),
    });
    final prefs = await SharedPreferences.getInstance();
    final source = JsonDonateSource(
      prefs: prefs,
      now: _Clock(DateTime(2026, 6, 1)).call,
      timeout: const Duration(milliseconds: 20),
      client: MockClient((req) => throw http.ClientException('offline')),
    );
    final wallets = await source.refresh();
    expect(wallets!.single.network, 'Base');
  });
}

void claimUrlTests() {
  group('parseDonateClaimUrl', () {
    test('accepts an https url', () {
      expect(
        parseDonateClaimUrl(
          '{"version":1,"claimUrl":"https://tg-music-support.x.workers.dev/","wallets":[]}',
        ),
        'https://tg-music-support.x.workers.dev/',
      );
    });
    test('empty for missing, non-https, malformed or wrong version', () {
      expect(parseDonateClaimUrl('{"version":1,"wallets":[]}'), '');
      expect(
        parseDonateClaimUrl('{"version":1,"claimUrl":"","wallets":[]}'),
        '',
      );
      expect(
        parseDonateClaimUrl(
          '{"version":1,"claimUrl":"http://a.b","wallets":[]}',
        ),
        '',
      );
      expect(
        parseDonateClaimUrl(
          '{"version":1,"claimUrl":"javascript:1","wallets":[]}',
        ),
        '',
      );
      expect(parseDonateClaimUrl('{"version":2,"claimUrl":"https://a.b"}'), '');
      expect(parseDonateClaimUrl('nope'), '');
    });
  });
}
