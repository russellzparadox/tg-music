import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/support/supporter_code.dart';

/// What tool/make_supporter_code.dart does, with the same library calls.
Future<String> _makeLikeTheTool(List<int> seed, String? label) async {
  final random = Random(42);
  final id = base32Encode(List<int>.generate(10, (_) => random.nextInt(256)));
  final payload = SupporterPayload(
    id: id,
    label: label,
    issuedAt: DateTime.utc(2026, 10, 20, 12),
  );
  return SupporterCodes.create(payload, seed);
}

void main() {
  test(
    'the generator output verifies with the public key from the key tool',
    () async {
      final seed = base64Decode(
        base64Encode(List<int>.generate(32, (i) => 200 - i)),
      );
      final publicKey = await SupporterCodes.publicKeyFor(seed);
      final code = await _makeLikeTheTool(seed, 'Dana');
      final p = await SupporterCodes.verify(code, publicKeyB64: publicKey);
      expect(p, isNotNull);
      expect(p!.label, 'Dana');
      expect(p.issuedAt, DateTime.utc(2026, 10, 20, 12));
    },
  );

  test('a code made without a label verifies with no label', () async {
    final seed = List<int>.generate(32, (i) => i);
    final publicKey = await SupporterCodes.publicKeyFor(seed);
    final code = await _makeLikeTheTool(seed, null);
    final p = await SupporterCodes.verify(code, publicKeyB64: publicKey);
    expect(p, isNotNull);
    expect(p!.label, isNull);
  });

  test('the public key derived from a seed is stable', () async {
    final seed = List<int>.generate(32, (i) => i);
    expect(
      await SupporterCodes.publicKeyFor(seed),
      await SupporterCodes.publicKeyFor(seed),
    );
  });
}
