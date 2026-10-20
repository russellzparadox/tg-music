// Run once by the owner: prints a new Ed25519 key pair for supporter codes.
//
//   dart run tool/gen_supporter_keys.dart
//
// Keep the signing key secret (GitHub secret SUPPORTER_SIGNING_KEY). The
// public key goes to the app (secret SUPPORTER_PUBLIC_KEY, or the constant in
// lib/support/supporter_key.dart). See docs/DONATIONS.md.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tg_music/support/supporter_code.dart';

Future<void> main() async {
  final random = Random.secure();
  final seed = List<int>.generate(32, (_) => random.nextInt(256));
  final publicKey = await SupporterCodes.publicKeyFor(seed);
  stdout.writeln('SUPPORTER_SIGNING_KEY=${base64Encode(seed)}');
  stdout.writeln('SUPPORTER_PUBLIC_KEY=$publicKey');
}
