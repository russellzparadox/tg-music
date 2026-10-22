// Chain constants and pure helpers: tx hash checks, amount parsing, and
// matching ERC20 Transfer logs. No I/O here.

// keccak256("Transfer(address,address,uint256)")
export const TRANSFER_TOPIC =
  '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef';

// Official stablecoin contracts. Note: USDT/USDC on BNB Smart Chain use 18
// decimals; on Ethereum they use 6.
export const CHAINS = {
  eth: {
    name: 'Ethereum (ERC20)',
    defaultConfirmations: 12,
    tokens: {
      '0xdac17f958d2ee523a2206206994597c13d831ec7': { symbol: 'USDT', decimals: 6 },
      '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48': { symbol: 'USDC', decimals: 6 },
    },
  },
  bsc: {
    name: 'BNB Smart Chain (BEP20)',
    defaultConfirmations: 15,
    tokens: {
      '0x55d398326f99059ff775485246999027b3197955': { symbol: 'USDT', decimals: 18 },
      '0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d': { symbol: 'USDC', decimals: 18 },
    },
  },
};

export function isTxHash(s) {
  return typeof s === 'string' && /^0x[0-9a-fA-F]{64}$/.test(s);
}

/** Decimal string ("2", "2.5") to integer units. Null if malformed. */
export function parseUnits(str, decimals) {
  const m = /^(\d+)(?:\.(\d+))?$/.exec(String(str).trim());
  if (!m) return null;
  const frac = m[2] ?? '';
  if (frac.length > decimals) {
    if (/[1-9]/.test(frac.slice(decimals))) return null;
  }
  const padded = (frac + '0'.repeat(decimals)).slice(0, decimals);
  return BigInt(m[1] + padded);
}

/** Integer units back to a decimal string, trimming trailing zeros. */
export function formatUnits(units, decimals) {
  const s = units.toString().padStart(decimals + 1, '0');
  const whole = s.slice(0, s.length - decimals);
  const frac = s.slice(s.length - decimals).replace(/0+$/, '');
  return frac ? `${whole}.${frac}` : whole;
}

/** Hex data of a Transfer log to BigInt. Null unless exactly one word. */
export function parseAmount(data) {
  if (typeof data !== 'string' || !/^0x[0-9a-fA-F]{64}$/.test(data)) return null;
  return BigInt(data);
}

function topicAddress(topic) {
  if (typeof topic !== 'string' || !/^0x[0-9a-fA-F]{64}$/.test(topic)) return null;
  return '0x' + topic.slice(26).toLowerCase();
}

/**
 * Looks through a receipt's logs for official-token transfers to [address].
 * Returns { credited: BigInt-free USD string total, transfers: [...],
 * otherTokenToUs: bool }. Amounts are normalised to 18-decimal units so
 * USDT and USDC add up.
 */
export function matchTransfers(logs, chainKey, address) {
  const chain = CHAINS[chainKey];
  const to = address.toLowerCase();
  const transfers = [];
  let otherTokenToUs = false;
  let total = 0n; // in 1e18 units
  for (const log of Array.isArray(logs) ? logs : []) {
    if (!log || !Array.isArray(log.topics)) continue;
    if (log.topics.length !== 3) continue;
    if (String(log.topics[0]).toLowerCase() !== TRANSFER_TOPIC) continue;
    if (topicAddress(log.topics[2]) !== to) continue;
    const contract = String(log.address || '').toLowerCase();
    const token = chain.tokens[contract];
    if (!token) {
      otherTokenToUs = true;
      continue;
    }
    const amount = parseAmount(log.data);
    if (amount === null) continue;
    transfers.push({ symbol: token.symbol, amount, decimals: token.decimals });
    total += amount * 10n ** BigInt(18 - token.decimals);
  }
  return { total, transfers, otherTokenToUs };
}

/** Evaluates a receipt. Returns { ok: true, usd } or { ok: false, error, message }. */
export function evaluateReceipt({ receipt, latestBlock, chainKey, address, minUsd, minConfirmations }) {
  const chain = CHAINS[chainKey];
  if (!receipt) {
    return {
      ok: false,
      error: 'not_found',
      message:
        'Transaction not found yet. If you just sent it, wait a minute or two and try again. Also check that you picked the right network.',
    };
  }
  if (receipt.status !== '0x1') {
    return {
      ok: false,
      error: 'tx_failed',
      message: 'That transaction failed on the blockchain, so no donation was received.',
    };
  }
  const blockNumber = Number(BigInt(receipt.blockNumber));
  const confirmations = Math.max(0, Number(latestBlock) - blockNumber + 1);
  if (confirmations < minConfirmations) {
    return {
      ok: false,
      error: 'not_confirmed',
      confirmations,
      required: minConfirmations,
      message: `The transaction has ${confirmations} of ${minConfirmations} confirmations on ${chain.name}. Wait a few minutes and try again.`,
    };
  }
  const { total, transfers, otherTokenToUs } = matchTransfers(receipt.logs, chainKey, address);
  if (transfers.length === 0) {
    return {
      ok: false,
      error: 'wrong_token_or_recipient',
      message: otherTokenToUs
        ? `That transaction sent a different token. Only USDT or USDC on ${chain.name} counts.`
        : `No USDT or USDC transfer to our address was found in that transaction on ${chain.name}. Check the network and the address you sent to.`,
    };
  }
  const min = parseUnits(minUsd, 18);
  if (min === null) {
    return { ok: false, error: 'server_config', message: 'The server is misconfigured. Try again later.' };
  }
  if (total < min) {
    return {
      ok: false,
      error: 'too_small',
      message: `The amount (${formatUnits(total, 18)} USD) is below the minimum of ${minUsd} USD.`,
    };
  }
  return { ok: true, usd: formatUnits(total, 18) };
}
