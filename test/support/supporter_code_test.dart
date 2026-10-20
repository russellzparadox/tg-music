import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/support/supporter_code.dart';

final List<int> _seed = List<int>.generate(32, (i) => i + 1);
final List<int> _otherSeed = List<int>.generate(32, (i) => 255 - i);

SupporterPayload _payload({String? label = 'Dana'}) => SupporterPayload(
  id: 'a1b2c3d4e5',
  label: label,
  issuedAt: DateTime.utc(2026, 10, 20),
);

void main() {
  test('base32 round trips and is case-insensitive', () {
    for (final bytes in [
      <int>[],
      [0],
      [255],
      [1, 2, 3, 4, 5],
      List<int>.generate(64, (i) => (i * 7) & 0xff),
    ]) {
      final text = base32Encode(bytes);
      expect(base32Decode(text), bytes);
      expect(base32Decode(text.toLowerCase()), bytes);
    }
  });

  test('base32 rejects characters outside the alphabet', () {
    expect(base32Decode('AB1'), isNull, reason: '1 is not in RFC 4648 base32');
    expect(base32Decode('AB!'), isNull);
  });

  test('a valid code verifies and returns its payload', () async {
    final code = await SupporterCodes.create(_payload(), _seed);
    final pk = await SupporterCodes.publicKeyFor(_seed);
    final p = await SupporterCodes.verify(code, publicKeyB64: pk);
    expect(p, isNotNull);
    expect(p!.id, 'a1b2c3d4e5');
    expect(p.label, 'Dana');
    expect(p.issuedAt, DateTime.utc(2026, 10, 20));
    expect(code.startsWith('TGM1-'), isTrue);
  });

  test('case, dashes, spaces and no label are all fine', () async {
    final pk = await SupporterCodes.publicKeyFor(_seed);
    final code = await SupporterCodes.create(_payload(label: null), _seed);
    final messy = '  ${code.toLowerCase().replaceAll('-', ' - ')}  ';
    final p = await SupporterCodes.verify(messy, publicKeyB64: pk);
    expect(p, isNotNull);
    expect(p!.label, isNull);
    expect(SupporterCodes.normalise(messy), SupporterCodes.normalise(code));
  });

  test('a tampered payload is rejected', () async {
    final pk = await SupporterCodes.publicKeyFor(_seed);
    final code = await SupporterCodes.create(_payload(), _seed);
    final parts = code.split('-');
    // Change the payload to say someone else; keep the old signature.
    final forged = SupporterPayload(
      id: 'zzzzzzzzzz',
      issuedAt: DateTime.utc(2026),
    );
    final forgedB32 = base32Encode(utf8.encode(jsonEncode(forged.toJson())));
    final tampered = '${parts[0]}-$forgedB32-${parts[2]}';
    expect(await SupporterCodes.verify(tampered, publicKeyB64: pk), isNull);
  });

  test('a code from another key is rejected', () async {
    final otherPk = await SupporterCodes.publicKeyFor(_otherSeed);
    final code = await SupporterCodes.create(_payload(), _seed);
    expect(await SupporterCodes.verify(code, publicKeyB64: otherPk), isNull);
  });

  test(
    'garbage, truncated and wrong-prefix input is rejected without throwing',
    () async {
      final pk = await SupporterCodes.publicKeyFor(_seed);
      final code = await SupporterCodes.create(_payload(), _seed);
      for (final bad in [
        '',
        'hello',
        'TGM1-',
        'TGM2${code.substring(4)}',
        code.substring(0, code.length - 5),
        '${code}XYZ!',
        code.replaceAll('TGM1', 'TGM1 ' * 2),
      ]) {
        expect(
          await SupporterCodes.verify(bad, publicKeyB64: pk),
          isNull,
          reason: bad,
        );
      }
    },
  );

  test('the placeholder key fails closed: no code verifies', () async {
    final code = await SupporterCodes.create(_payload(), _seed);
    expect(
      await SupporterCodes.verify(
        code,
        publicKeyB64: 'REPLACE_WITH_PUBLIC_KEY',
      ),
      isNull,
    );
    expect(await SupporterCodes.verify(code, publicKeyB64: ''), isNull);
    expect(await SupporterCodes.verify(code, publicKeyB64: '!!!'), isNull);
  });

  test(
    'the app default key is the placeholder until the owner sets one',
    () async {
      final code = await SupporterCodes.create(_payload(), _seed);
      expect(await SupporterCodes.verify(code), isNull);
    },
  );

  test('a wrong-length payload or signature is rejected', () async {
    final pk = await SupporterCodes.publicKeyFor(_seed);
    final code = await SupporterCodes.create(_payload(), _seed);
    final body = code.substring(5).replaceAll('-', '');
    // Drop one signature character: the split no longer gives 64 bytes.
    final short = 'TGM1-${body.substring(0, body.length - 1)}';
    expect(await SupporterCodes.verify(short, publicKeyB64: pk), isNull);
  });

  test('payload JSON with the wrong version or no id is rejected', () {
    expect(
      SupporterPayload.fromJson({'v': 2, 'id': 'x', 'issuedAt': 1}),
      isNull,
    );
    expect(
      SupporterPayload.fromJson({'v': 1, 'id': '', 'issuedAt': 1}),
      isNull,
    );
    expect(SupporterPayload.fromJson({'v': 1, 'id': 'x'}), isNull);
    expect(SupporterPayload.fromJson('x'), isNull);
  });
}
