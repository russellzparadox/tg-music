// TGM1 supporter codes, byte-compatible with lib/support/supporter_code.dart:
//   TGM1-<base32(payload JSON)>-<base32(Ed25519 signature)>
// payload = {"v":1,"id":"...","issuedAt":ms}. RFC 4648 base32, no padding.

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

export function base32Encode(bytes) {
  let out = '';
  let buffer = 0;
  let bits = 0;
  for (const b of bytes) {
    buffer = (buffer << 8) | (b & 0xff);
    bits += 8;
    while (bits >= 5) {
      out += ALPHABET[(buffer >>> (bits - 5)) & 31];
      bits -= 5;
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits > 0) out += ALPHABET[(buffer << (5 - bits)) & 31];
  return out;
}

export function base32Decode(text) {
  const s = text.toUpperCase();
  const out = [];
  let buffer = 0;
  let bits = 0;
  for (const ch of s) {
    const v = ALPHABET.indexOf(ch);
    if (v < 0) return null;
    buffer = (buffer << 5) | v;
    bits += 5;
    if (bits >= 8) {
      out.push((buffer >>> (bits - 8)) & 0xff);
      bits -= 8;
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits >= 5 || buffer !== 0) return null;
  return Uint8Array.from(out);
}

function b64ToBytes(b64) {
  const bin = atob(b64.trim());
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

// PKCS#8 header for an Ed25519 private key; the 32-byte seed follows.
const PKCS8_PREFIX = Uint8Array.from([
  0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20,
]);

/** Imports the base64 32-byte seed (SUPPORTER_SIGNING_KEY) as a signing key. */
export async function importSigningKey(seedB64) {
  let seed;
  try {
    seed = b64ToBytes(seedB64);
  } catch {
    throw new Error('bad_key');
  }
  if (seed.length !== 32) throw new Error('bad_key');
  const pkcs8 = new Uint8Array(PKCS8_PREFIX.length + 32);
  pkcs8.set(PKCS8_PREFIX);
  pkcs8.set(seed, PKCS8_PREFIX.length);
  return crypto.subtle.importKey('pkcs8', pkcs8, { name: 'Ed25519' }, false, ['sign']);
}

/** Same txs always give the same id: first 10 bytes of SHA-256, base32. */
export async function claimId(chainKey, txHash) {
  const data = new TextEncoder().encode(`tgm-claim:${chainKey}:${txHash.toLowerCase()}`);
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', data));
  return base32Encode(digest.slice(0, 10));
}

/** Signs a payload object {v,id,issuedAt} and returns the TGM1 code. */
export async function makeCode(key, payload) {
  const message = new TextEncoder().encode(JSON.stringify(payload));
  const sig = new Uint8Array(await crypto.subtle.sign({ name: 'Ed25519' }, key, message));
  return `TGM1-${base32Encode(message)}-${base32Encode(sig)}`;
}

export function claimPayload(id, issuedAtMs) {
  return { v: 1, id, issuedAt: issuedAtMs };
}
