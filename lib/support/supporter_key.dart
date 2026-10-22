/// Public key that checks supporter codes (Ed25519, base64, 32 bytes).
///
/// Codes are signed by the Cloudflare Worker in cloudflare/ (and by
/// tool/make_supporter_code.dart) with the matching private key, kept only in
/// the SUPPORTER_SIGNING_KEY secret (docs/DONATIONS.md). Override at build
/// time with `--dart-define=SUPPORTER_PUBLIC_KEY=...`; an empty define (an
/// unset CI secret) falls back to the built-in key.
const String _kBuiltInSupporterPublicKey =
    'ScVAkZkkWznQwUZ79PEf/O6zo+xd9kNWHY5upFzvxzI=';

const String _kSupporterPublicKeyDefine = String.fromEnvironment(
  'SUPPORTER_PUBLIC_KEY',
);

const String kSupporterPublicKey = _kSupporterPublicKeyDefine == ''
    ? _kBuiltInSupporterPublicKey
    : _kSupporterPublicKeyDefine;
