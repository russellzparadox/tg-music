import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'supporter_key.dart';

/// Supporter codes: `TGM1-<base32 payload>-<base32 signature>`.
///
/// The payload is the UTF-8 JSON `{"v":1,"id":"...","label":"...","issuedAt":ms}`.
/// The signature is Ed25519 over the payload bytes. The app checks it offline
/// with the public key in supporter_key.dart. Matching ignores case, spaces
/// and dashes.
class SupporterPayload {
  const SupporterPayload({
    required this.id,
    required this.issuedAt,
    this.label,
  });

  static const int version = 1;

  final String id;
  final String? label;
  final DateTime issuedAt;

  Map<String, Object?> toJson() => {
    'v': version,
    'id': id,
    if (label != null) 'label': label,
    'issuedAt': issuedAt.millisecondsSinceEpoch,
  };

  /// Null unless the JSON is a version-1 payload with an id.
  static SupporterPayload? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json['v'] != version) return null;
    final id = json['id'];
    final issued = json['issuedAt'];
    if (id is! String || id.isEmpty || issued is! int) return null;
    final label = json['label'];
    return SupporterPayload(
      id: id,
      label: label is String && label.trim().isNotEmpty ? label.trim() : null,
      issuedAt: DateTime.fromMillisecondsSinceEpoch(issued, isUtc: true),
    );
  }
}

class SupporterCodes {
  SupporterCodes._();

  static const String prefix = 'TGM1';
  static const int _signatureBytes = 64;

  /// Base32 length of the 64-byte signature, without padding.
  static const int _signatureChars = 103;

  static final Ed25519 _algorithm = Ed25519();

  /// Upper case, no spaces or dashes. The form every comparison uses.
  static String normalise(String raw) =>
      raw.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');

  /// Makes a code from [payload], signed with the 32-byte [seed].
  static Future<String> create(SupporterPayload payload, List<int> seed) async {
    final keyPair = await _algorithm.newKeyPairFromSeed(seed);
    final message = utf8.encode(jsonEncode(payload.toJson()));
    final sig = await _algorithm.sign(message, keyPair: keyPair);
    return '$prefix-${base32Encode(message)}-${base32Encode(sig.bytes)}';
  }

  /// The public key of [seed], base64, for supporter_key.dart.
  static Future<String> publicKeyFor(List<int> seed) async {
    final keyPair = await _algorithm.newKeyPairFromSeed(seed);
    final pk = await keyPair.extractPublicKey();
    return base64Encode(pk.bytes);
  }

  /// The payload when [raw] is a valid code signed by [publicKeyB64], else
  /// null. Fails closed: a placeholder or malformed key verifies nothing.
  static Future<SupporterPayload?> verify(
    String raw, {
    String publicKeyB64 = kSupporterPublicKey,
  }) async {
    try {
      final pkBytes = _decodeKey(publicKeyB64);
      if (pkBytes == null) return null;
      final text = normalise(raw);
      if (!text.startsWith(prefix)) return null;
      final body = text.substring(prefix.length);
      if (body.length <= _signatureChars) return null;
      final payloadB32 = body.substring(0, body.length - _signatureChars);
      final sigB32 = body.substring(body.length - _signatureChars);
      final message = base32Decode(payloadB32);
      final sigBytes = base32Decode(sigB32);
      if (message == null || sigBytes == null) return null;
      if (sigBytes.length != _signatureBytes) return null;
      final ok = await _algorithm.verify(
        message,
        signature: Signature(
          sigBytes,
          publicKey: SimplePublicKey(pkBytes, type: KeyPairType.ed25519),
        ),
      );
      if (!ok) return null;
      return SupporterPayload.fromJson(jsonDecode(utf8.decode(message)));
    } catch (_) {
      return null;
    }
  }

  static List<int>? _decodeKey(String b64) {
    try {
      final bytes = base64Decode(b64.trim());
      return bytes.length == 32 ? bytes : null;
    } catch (_) {
      return null;
    }
  }
}

const String _base32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

/// RFC 4648 base32 without padding.
String base32Encode(List<int> bytes) {
  final out = StringBuffer();
  var buffer = 0;
  var bits = 0;
  for (final b in bytes) {
    buffer = (buffer << 8) | (b & 0xff);
    bits += 8;
    while (bits >= 5) {
      out.write(_base32Alphabet[(buffer >> (bits - 5)) & 31]);
      bits -= 5;
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits > 0) {
    out.write(_base32Alphabet[(buffer << (5 - bits)) & 31]);
  }
  return out.toString();
}

/// Inverse of [base32Encode]. Case-insensitive. Null on any other character
/// or on a length that cannot come from whole bytes.
List<int>? base32Decode(String text) {
  final s = text.toUpperCase();
  final out = <int>[];
  var buffer = 0;
  var bits = 0;
  for (var i = 0; i < s.length; i++) {
    final v = _base32Alphabet.indexOf(s[i]);
    if (v < 0) return null;
    buffer = (buffer << 5) | v;
    bits += 5;
    if (bits >= 8) {
      out.add((buffer >> (bits - 8)) & 0xff);
      bits -= 8;
    }
    buffer &= (1 << bits) - 1;
  }
  // Leftover bits must be zero padding, fewer than 5 of them.
  if (bits >= 5 || buffer != 0) return null;
  return out;
}
