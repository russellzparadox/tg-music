import { base32Decode } from '../src/code.js';

// Mirrors SupporterCodes.verify in lib/support/supporter_code.dart.
export async function appVerify(raw, publicKeyRaw) {
  const text = raw.toUpperCase().replace(/[\s-]/g, '');
  if (!text.startsWith('TGM1')) return null;
  const body = text.slice(4);
  const SIG_CHARS = 103;
  if (body.length <= SIG_CHARS) return null;
  const message = base32Decode(body.slice(0, body.length - SIG_CHARS));
  const sig = base32Decode(body.slice(body.length - SIG_CHARS));
  if (!message || !sig || sig.length !== 64) return null;
  const pub = await crypto.subtle.importKey('raw', publicKeyRaw, { name: 'Ed25519' }, false, ['verify']);
  if (!(await crypto.subtle.verify({ name: 'Ed25519' }, pub, sig, message))) return null;
  const json = JSON.parse(new TextDecoder().decode(message));
  if (json.v !== 1 || typeof json.id !== 'string' || !json.id || !Number.isInteger(json.issuedAt)) return null;
  return json;
}
