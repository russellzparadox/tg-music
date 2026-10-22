import test from 'node:test';
import assert from 'node:assert/strict';
import { appVerify } from './helpers.js';
import { base32Decode, base32Encode, claimId, claimPayload, importSigningKey, makeCode } from '../src/code.js';

// Throwaway keypair: build the PKCS8 seed form and read the public key out.
async function throwaway() {
  const pair = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign', 'verify']);
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey('pkcs8', pair.privateKey));
  const seed = pkcs8.slice(pkcs8.length - 32);
  const pub = new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey));
  return { seedB64: Buffer.from(seed).toString('base64'), pub };
}

test('base32 round trip and RFC vectors', () => {
  assert.equal(base32Encode(new TextEncoder().encode('foobar')), 'MZXW6YTBOI');
  for (const n of [0, 1, 2, 3, 4, 5, 10, 64]) {
    const bytes = Uint8Array.from({ length: n }, (_, i) => (i * 37 + 11) & 0xff);
    assert.deepEqual(base32Decode(base32Encode(bytes)), bytes);
  }
  assert.equal(base32Decode('A1'), null);
});

test('a worker-signed code verifies with the app logic, and is deterministic', async () => {
  const { seedB64, pub } = await throwaway();
  const key = await importSigningKey(seedB64);
  const hash = '0x' + 'ab'.repeat(32);
  const id = await claimId('bsc', hash);
  const code = await makeCode(key, claimPayload(id, 1_700_000_000_000));
  const again = await makeCode(await importSigningKey(seedB64), claimPayload(await claimId('bsc', hash.toUpperCase().replace('0X', '0x')), 1_700_000_000_000));
  assert.equal(code, again);
  assert.match(code, /^TGM1-[A-Z2-7]+-[A-Z2-7]{103}$/);
  const payload = await appVerify(code, pub);
  assert.equal(payload.id, id);
  assert.equal(payload.issuedAt, 1_700_000_000_000);
  // Different chain or tx gives a different id.
  assert.notEqual(await claimId('eth', hash), id);
  // Tampering or a different key fails.
  const bad = code.slice(0, -1) + (code.endsWith('A') ? 'B' : 'A');
  assert.equal(await appVerify(bad, pub), null);
  assert.equal(await appVerify(code, (await throwaway()).pub), null);
  // Spaces, dashes and case do not matter.
  assert.ok(await appVerify(code.toLowerCase().replaceAll('-', ' '), pub));
});

test('importSigningKey rejects bad keys', async () => {
  await assert.rejects(importSigningKey('not base64!!'));
  await assert.rejects(importSigningKey(Buffer.alloc(31).toString('base64')));
});
