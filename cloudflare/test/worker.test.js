import test from 'node:test';
import assert from 'node:assert/strict';
import worker, { handleClaim } from '../src/worker.js';
import { TRANSFER_TOPIC } from '../src/chain.js';
import { appVerify } from './helpers.js';

const US = '0x3677eBE35E671BF23A4c7dFA4995D7Be7B55e078';
const HASH = '0x' + 'cd'.repeat(32);

async function envWithKey() {
  const pair = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign', 'verify']);
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey('pkcs8', pair.privateKey));
  return {
    pub: new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey)),
    env: {
      SUPPORTER_SIGNING_KEY: Buffer.from(pkcs8.slice(-32)).toString('base64'),
      ADDRESS: US,
      MIN_USD: '2',
      ETH_CONFIRMATIONS: '12',
      BSC_CONFIRMATIONS: '15',
      ETH_RPC_URLS: 'https://a.example,https://b.example',
      BSC_RPC_URLS: 'https://c.example',
    },
  };
}

function rpc({ receipt, latest = 1000, down = [] }) {
  return async (url, init) => {
    if (down.includes(new URL(url).host)) throw new Error('down');
    const { method } = JSON.parse(init.body);
    const result =
      method === 'eth_getTransactionReceipt' ? receipt
      : method === 'eth_blockNumber' ? '0x' + latest.toString(16)
      : method === 'eth_getBlockByNumber' ? { timestamp: '0x6553f100' }
      : null;
    return new Response(JSON.stringify({ jsonrpc: '2.0', id: 1, result }));
  };
}

const req = (body) => new Request('https://x/api/claim', { method: 'POST', body: typeof body === 'string' ? body : JSON.stringify(body) });
const word = (n) => '0x' + n.toString(16).padStart(64, '0');
const bscReceipt = (amount, block = 900) => ({
  status: '0x1',
  blockNumber: '0x' + block.toString(16),
  logs: [{
    address: '0x55d398326f99059fF775485246999027B3197955',
    topics: [TRANSFER_TOPIC, word(1n), '0x' + '0'.repeat(24) + US.slice(2).toLowerCase()],
    data: word(amount),
  }],
});

test('claim success returns a code the app verifies; fallback RPC works', async () => {
  const { env, pub } = await envWithKey();
  const res = await handleClaim(req({ chain: 'eth', txHash: HASH }), env, async (url, init) => {
    if (url.includes('a.example')) throw new Error('down');
    return rpc({ receipt: { ...bscReceipt(0n), logs: [{
      address: '0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48',
      topics: [TRANSFER_TOPIC, word(1n), '0x' + '0'.repeat(24) + US.slice(2).toLowerCase()],
      data: word(5_000_000n),
    }] } })(url, init);
  });
  const j = await res.json();
  assert.equal(res.status, 200);
  assert.equal(j.amountUsd, '5');
  const payload = await appVerify(j.code, pub);
  assert.equal(payload.issuedAt, 0x6553f100 * 1000);
});

test('BSC uses 18 decimals and 15 confirmations', async () => {
  const { env } = await envWithKey();
  const ok = await handleClaim(req({ chain: 'bsc', txHash: HASH }), env, rpc({ receipt: bscReceipt(2n * 10n ** 18n), latest: 914 }));
  assert.equal(ok.status, 200);
  const early = await handleClaim(req({ chain: 'bsc', txHash: HASH }), env, rpc({ receipt: bscReceipt(2n * 10n ** 18n), latest: 912 }));
  const j = await early.json();
  assert.equal(early.status, 409);
  assert.equal(j.confirmations, 13);
  const tiny = await handleClaim(req({ chain: 'bsc', txHash: HASH }), env, rpc({ receipt: bscReceipt(2_000_000n), latest: 2000 }));
  assert.equal((await tiny.json()).error, 'too_small');
});

test('error cases', async () => {
  const { env } = await envWithKey();
  const f = rpc({ receipt: null });
  assert.equal((await (await handleClaim(req('nope'), env, f)).json()).error, 'bad_request');
  assert.equal((await (await handleClaim(req({ chain: 'btc', txHash: HASH }), env, f)).json()).error, 'bad_chain');
  assert.equal((await (await handleClaim(req({ chain: 'eth', txHash: '0x12' }), env, f)).json()).error, 'bad_hash');
  const nf = await handleClaim(req({ chain: 'eth', txHash: HASH }), env, f);
  assert.equal(nf.status, 404);
  assert.equal((await nf.json()).error, 'not_found');
  const dead = await handleClaim(req({ chain: 'eth', txHash: HASH }), env, async () => { throw new Error('x'); });
  assert.equal(dead.status, 502);
  const nokey = await handleClaim(req({ chain: 'eth', txHash: HASH }), { ...env, SUPPORTER_SIGNING_KEY: '' }, f);
  assert.equal(nokey.status, 503);
});

test('routes', async () => {
  const { env } = await envWithKey();
  const page = await worker.fetch(new Request('https://x/'), env);
  assert.equal(page.status, 200);
  assert.match(await page.text(), /3677eBE35E671BF23A4c7dFA4995D7Be7B55e078/);
  assert.equal((await worker.fetch(new Request('https://x/api/claim'), env)).status, 405);
  assert.equal((await worker.fetch(new Request('https://x/nope'), env)).status, 404);
});
