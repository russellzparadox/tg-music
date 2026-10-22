import test from 'node:test';
import assert from 'node:assert/strict';
import {
  CHAINS, TRANSFER_TOPIC, evaluateReceipt, formatUnits, isTxHash, matchTransfers, parseAmount, parseUnits,
} from '../src/chain.js';

const US = '0x3677eBE35E671BF23A4c7dFA4995D7Be7B55e078';
const pad = (a) => '0x' + '0'.repeat(24) + a.toLowerCase().replace(/^0x/, '');
const word = (n) => '0x' + n.toString(16).padStart(64, '0');
const BSC_USDT = '0x55d398326f99059fF775485246999027B3197955';
const ETH_USDC = '0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48';
const other = '0x1111111111111111111111111111111111111111';

const log = (contract, to, amount) => ({
  address: contract,
  topics: [TRANSFER_TOPIC, pad(other), pad(to)],
  data: word(amount),
});

test('isTxHash', () => {
  assert.ok(isTxHash('0x' + 'ab'.repeat(32)));
  assert.ok(!isTxHash('0x' + 'ab'.repeat(31)));
  assert.ok(!isTxHash('ab'.repeat(32)));
  assert.ok(!isTxHash('0x' + 'zz'.repeat(32)));
  assert.ok(!isTxHash(null));
});

test('parseUnits and formatUnits', () => {
  assert.equal(parseUnits('2', 6), 2_000_000n);
  assert.equal(parseUnits('2.5', 6), 2_500_000n);
  assert.equal(parseUnits('2', 18), 2n * 10n ** 18n);
  assert.equal(parseUnits('0.000001', 6), 1n);
  assert.equal(parseUnits('0.0000001', 6), null);
  assert.equal(parseUnits('abc', 6), null);
  assert.equal(parseUnits('-1', 6), null);
  assert.equal(formatUnits(2_500_000n, 6), '2.5');
  assert.equal(formatUnits(2n * 10n ** 18n, 18), '2');
  assert.equal(formatUnits(5n, 18), '0.000000000000000005');
});

test('parseAmount', () => {
  assert.equal(parseAmount(word(1234567n)), 1234567n);
  assert.equal(parseAmount('0x1234'), null);
  assert.equal(parseAmount(undefined), null);
});

test('matchTransfers: 6 decimals on Ethereum, 18 on BSC', () => {
  const eth = matchTransfers([log(ETH_USDC, US, 2_000_000n)], 'eth', US);
  assert.equal(formatUnits(eth.total, 18), '2');
  const bsc = matchTransfers([log(BSC_USDT, US, 3n * 10n ** 18n)], 'bsc', US);
  assert.equal(formatUnits(bsc.total, 18), '3');
});

test('matchTransfers: ignores wrong recipient, wrong contract, other chain tokens', () => {
  assert.equal(matchTransfers([log(ETH_USDC, other, 5_000_000n)], 'eth', US).transfers.length, 0);
  const r = matchTransfers([log(other, US, 5_000_000n)], 'eth', US);
  assert.equal(r.transfers.length, 0);
  assert.ok(r.otherTokenToUs);
  // BSC token address on Ethereum does not count.
  assert.equal(matchTransfers([log(BSC_USDT, US, 5n * 10n ** 18n)], 'eth', US).transfers.length, 0);
  // Transfer with 4 topics (ERC721) is not ours.
  const nft = { ...log(ETH_USDC, US, 1n), topics: [TRANSFER_TOPIC, pad(other), pad(US), word(1n)] };
  assert.equal(matchTransfers([nft], 'eth', US).transfers.length, 0);
});

test('address match is case-insensitive', () => {
  assert.equal(matchTransfers([log(ETH_USDC, US.toUpperCase().replace('0X', '0x'), 2_000_000n)], 'eth', US).transfers.length, 1);
});

const base = (over = {}) => ({
  receipt: { status: '0x1', blockNumber: '0x64', logs: [log(ETH_USDC, US, 2_000_000n)] },
  latestBlock: 100 + 11,
  chainKey: 'eth',
  address: US,
  minUsd: '2',
  minConfirmations: 12,
  ...over,
});

test('evaluateReceipt: success at exactly 12 confirmations', () => {
  const r = evaluateReceipt(base());
  assert.ok(r.ok);
  assert.equal(r.usd, '2');
});

test('evaluateReceipt: not found, failed, unconfirmed, wrong token, too small', () => {
  assert.equal(evaluateReceipt(base({ receipt: null })).error, 'not_found');
  assert.equal(evaluateReceipt(base({ receipt: { status: '0x0', blockNumber: '0x64', logs: [] } })).error, 'tx_failed');
  const c = evaluateReceipt(base({ latestBlock: 105 }));
  assert.equal(c.error, 'not_confirmed');
  assert.equal(c.confirmations, 6);
  assert.match(c.message, /6 of 12/);
  const w = evaluateReceipt(base({ receipt: { status: '0x1', blockNumber: '0x64', logs: [log(other, US, 9_000_000n)] } }));
  assert.equal(w.error, 'wrong_token_or_recipient');
  const none = evaluateReceipt(base({ receipt: { status: '0x1', blockNumber: '0x64', logs: [] } }));
  assert.equal(none.error, 'wrong_token_or_recipient');
  const small = evaluateReceipt(base({ receipt: { status: '0x1', blockNumber: '0x64', logs: [log(ETH_USDC, US, 1_999_999n)] } }));
  assert.equal(small.error, 'too_small');
});

test('chain table has the expected decimals', () => {
  assert.equal(CHAINS.eth.tokens['0xdac17f958d2ee523a2206206994597c13d831ec7'].decimals, 6);
  assert.equal(CHAINS.bsc.tokens['0x55d398326f99059ff775485246999027b3197955'].decimals, 18);
  assert.equal(CHAINS.bsc.tokens['0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d'].decimals, 18);
});
