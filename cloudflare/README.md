# TG Music support worker

A Cloudflare Worker (plain JavaScript, no build step) where a donor pastes the
transaction hash of a USDT or USDC donation and gets a supporter code.

- `GET /` shows how to donate and the claim form.
- `POST /api/claim` with `{"chain":"bsc"|"eth","txHash":"0x..."}` checks the
  transaction through public RPC endpoints and returns `{"ok":true,"code":"TGM1-..."}`
  or `{"ok":false,"error":"...","message":"..."}`.

A donation counts when the receipt succeeded, has enough confirmations
(Ethereum 12, BNB Smart Chain 15), and holds an ERC20 `Transfer` from the
official USDT or USDC contract to our address of at least `MIN_USD`:

| Chain | USDT | USDC | Decimals |
| --- | --- | --- | --- |
| Ethereum | `0xdAC17F958D2ee523a2206206994597C13D831ec7` | `0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48` | 6 |
| BNB Smart Chain | `0x55d398326f99059fF775485246999027B3197955` | `0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d` | 18 |

The code is `TGM1-<base32 payload>-<base32 Ed25519 signature>`, byte-compatible
with `lib/support/supporter_code.dart`. It is deterministic per transaction
(id = hash of chain and tx hash, issuedAt = block time, Ed25519 is
deterministic), so no storage is needed and the same tx always gives the same
code. The worker never logs the key, codes or request bodies.

## Setup

1. Secrets (see `docs/DONATIONS.md`): `SUPPORTER_SIGNING_KEY` is the base64
   32-byte seed printed by `dart run tool/gen_supporter_keys.dart`.
   Manually: `npx wrangler secret put SUPPORTER_SIGNING_KEY`.
2. Settings live in `wrangler.toml` under `[vars]`: `ADDRESS`, `MIN_USD`,
   `ETH_CONFIRMATIONS`, `BSC_CONFIRMATIONS`, `ETH_RPC_URLS`, `BSC_RPC_URLS`
   (comma-separated, tried in order).
3. Deploy: push to `main` (the `Deploy support worker` workflow) or
   `npx wrangler deploy`. The page is at
   `https://tg-music-support.<your-subdomain>.workers.dev`. Put that URL in
   `support/donate.json` as `claimUrl`.

## Tests

```
cd cloudflare
node --test
```

No dependencies. Needs Node 20 or newer (WebCrypto Ed25519).
