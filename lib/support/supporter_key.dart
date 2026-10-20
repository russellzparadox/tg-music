/// Public key that checks supporter codes (Ed25519, base64, 32 bytes).
///
/// The placeholder is not a valid key, so until the owner runs the one-time
/// setup (docs/DONATIONS.md) no code verifies. Override at build time with
/// `--dart-define=SUPPORTER_PUBLIC_KEY=...`.
const String kSupporterPublicKey = String.fromEnvironment(
  'SUPPORTER_PUBLIC_KEY',
  defaultValue: 'REPLACE_WITH_PUBLIC_KEY',
);
