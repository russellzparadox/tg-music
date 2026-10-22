// Minimal JSON-RPC client with fallback across several public endpoints.

export function parseUrls(list) {
  return String(list || '')
    .split(',')
    .map((s) => s.trim())
    .filter((s) => /^https:\/\//.test(s));
}

async function callOne(url, method, params, fetchFn) {
  const res = await fetchFn(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
    signal: AbortSignal.timeout(6000),
  });
  if (!res.ok) throw new Error(`http_${res.status}`);
  const json = await res.json();
  if (json.error) throw new Error('rpc_error');
  return json.result ?? null;
}

/**
 * Tries each URL in order. Returns the first non-null result. If some
 * endpoints answered null and none gave a value, returns null (a real
 * "not found"). Throws 'rpc_unavailable' when no endpoint answered at all.
 */
export async function rpcCall(urls, method, params, fetchFn = fetch) {
  let answered = false;
  for (const url of urls) {
    try {
      const result = await callOne(url, method, params, fetchFn);
      answered = true;
      if (result !== null) return result;
    } catch {
      // try the next endpoint
    }
  }
  if (answered) return null;
  throw new Error('rpc_unavailable');
}
