import { CHAINS, evaluateReceipt, isTxHash } from './chain.js';
import { claimId, claimPayload, importSigningKey, makeCode } from './code.js';
import { renderPage } from './page.js';
import { parseUrls, rpcCall } from './rpc.js';

const JSON_HEADERS = {
  'content-type': 'application/json; charset=utf-8',
  'cache-control': 'no-store',
  'x-content-type-options': 'nosniff',
};

function reply(status, body) {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

function fail(status, error, message, extra = {}) {
  return reply(status, { ok: false, error, message, ...extra });
}

function intVar(v, fallback) {
  const n = Number.parseInt(v, 10);
  return Number.isFinite(n) && n >= 0 ? n : fallback;
}

/** Handles POST /api/claim. [fetchFn] is injectable for tests. */
export async function handleClaim(request, env, fetchFn = fetch) {
  let body;
  try {
    const text = await request.text();
    if (text.length > 1024) return fail(413, 'bad_request', 'Request too large.');
    body = JSON.parse(text);
  } catch {
    return fail(400, 'bad_request', 'Send JSON like {"chain":"bsc","txHash":"0x..."}.');
  }
  const chainKey = body && typeof body.chain === 'string' ? body.chain.toLowerCase() : '';
  const chain = CHAINS[chainKey];
  if (!chain) return fail(400, 'bad_chain', 'Pick Ethereum or BNB Smart Chain.');
  const txHash = body && typeof body.txHash === 'string' ? body.txHash.trim() : '';
  if (!isTxHash(txHash)) {
    return fail(
      400,
      'bad_hash',
      'That is not a transaction hash. It starts with 0x and has 64 more characters (letters a-f and digits).',
    );
  }
  if (!env.SUPPORTER_SIGNING_KEY || !env.ADDRESS) {
    return fail(503, 'server_config', 'The code service is not set up yet. Try again later.');
  }
  let key;
  try {
    key = await importSigningKey(env.SUPPORTER_SIGNING_KEY);
  } catch {
    return fail(503, 'server_config', 'The code service is not set up yet. Try again later.');
  }

  const urls = parseUrls(chainKey === 'eth' ? env.ETH_RPC_URLS : env.BSC_RPC_URLS);
  const minConfirmations = intVar(
    chainKey === 'eth' ? env.ETH_CONFIRMATIONS : env.BSC_CONFIRMATIONS,
    chain.defaultConfirmations,
  );
  const minUsd = env.MIN_USD || '2';

  let receipt;
  let latest;
  try {
    receipt = await rpcCall(urls, 'eth_getTransactionReceipt', [txHash.toLowerCase()], fetchFn);
    if (receipt) latest = Number(BigInt(await rpcCall(urls, 'eth_blockNumber', [], fetchFn)));
  } catch {
    return fail(502, 'rpc_unavailable', 'Could not reach the blockchain right now. Try again in a minute.');
  }

  const result = evaluateReceipt({
    receipt,
    latestBlock: latest,
    chainKey,
    address: env.ADDRESS,
    minUsd,
    minConfirmations,
  });
  if (!result.ok) {
    const { ok, error, message, ...extra } = result;
    const status = error === 'not_found' ? 404 : error === 'not_confirmed' ? 409 : error === 'server_config' ? 503 : 422;
    return fail(status, error, message, extra);
  }

  // Deterministic issue time: the block's own timestamp.
  let issuedAt;
  try {
    const block = await rpcCall(urls, 'eth_getBlockByNumber', [receipt.blockNumber, false], fetchFn);
    issuedAt = Number(BigInt(block.timestamp)) * 1000;
  } catch {
    return fail(502, 'rpc_unavailable', 'Could not reach the blockchain right now. Try again in a minute.');
  }
  const id = await claimId(chainKey, txHash);
  const code = await makeCode(key, claimPayload(id, issuedAt));
  return reply(200, { ok: true, code, amountUsd: result.usd });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === '/' || url.pathname === '') {
      if (request.method !== 'GET' && request.method !== 'HEAD') {
        return new Response('Method not allowed', { status: 405, headers: { allow: 'GET, HEAD' } });
      }
      return new Response(renderPage(env), {
        headers: {
          'content-type': 'text/html; charset=utf-8',
          'cache-control': 'public, max-age=300',
          'content-security-policy':
            "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'",
          'x-content-type-options': 'nosniff',
          'referrer-policy': 'no-referrer',
        },
      });
    }
    if (url.pathname === '/api/claim') {
      if (request.method !== 'POST') {
        return new Response('Method not allowed', { status: 405, headers: { allow: 'POST' } });
      }
      return handleClaim(request, env);
    }
    return new Response('Not found', { status: 404 });
  },
};
