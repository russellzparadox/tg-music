// Makes one supporter code. Reads the signing key from SUPPORTER_SIGNING_KEY
// (base64 of the 32-byte seed from gen_supporter_keys.dart).
//
//   SUPPORTER_SIGNING_KEY=... dart run tool/make_supporter_code.dart --label Dana
//
// Prints only the code on stdout.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tg_music/support/supporter_code.dart';

Future<void> main(List<String> args) async {
  String? label;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--label' && i + 1 < args.length) label = args[++i];
  }
  final key = Platform.environment['SUPPORTER_SIGNING_KEY'];
  if (key == null || key.isEmpty) {
    stderr.writeln('SUPPORTER_SIGNING_KEY is not set.');
    exitCode = 2;
    return;
  }
  final List<int> seed;
  try {
    seed = base64Decode(key.trim());
  } catch (_) {
    stderr.writeln('SUPPORTER_SIGNING_KEY is not base64.');
    exitCode = 2;
    return;
  }
  if (seed.length != 32) {
    stderr.writeln('SUPPORTER_SIGNING_KEY must be 32 bytes.');
    exitCode = 2;
    return;
  }
  final random = Random.secure();
  final id = base32Encode(List<int>.generate(10, (_) => random.nextInt(256)));
  final payload = SupporterPayload(
    id: id,
    label: label?.trim().isEmpty ?? true ? null : label!.trim(),
    issuedAt: DateTime.now().toUtc(),
  );
  stdout.writeln(await SupporterCodes.create(payload, seed));
}
