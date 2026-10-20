# Donation wallets

`donate.json` lists the crypto addresses shown in Settings > Remove ads (the
Support screen). The app reads it from GitHub (at most once a day) and keeps
the copy the app shipped with as a fallback, so it still works offline.

Donations are crypto only: USDT or USDC. Each entry is one card.

## Format

```json
{
  "version": 1,
  "wallets": [
    {
      "coin": "USDT",
      "network": "BNB Smart Chain (BEP20)",
      "address": "0x3677eBE35E671BF23A4c7dFA4995D7Be7B55e078"
    }
  ]
}
```

| Field | Required | Notes |
| --- | --- | --- |
| `coin` | yes | `USDT` or `USDC`. Other coins are skipped. |
| `network` | yes | The chain name, shown in large text, e.g. `TRON (TRC20)`, `TON`, `Ethereum (ERC20)`, `Polygon`, `Base`, `Solana`. |
| `address` | yes | At least 10 characters, no spaces. |
| `memo` | no | A tag or memo the sender must add (for TON, XRP and similar). |

## Adding an address

1. Add one object per coin and network you accept. Copy the address exactly.
2. Check the file is valid JSON.
3. Commit to `main`. Phones pick it up within a day.
4. Keep `support/donate.json` in step with the bundled copy: it is the same
   file (listed under `assets:` in pubspec.yaml), so one edit updates both.

Each card tells the donor to "Send only <coin> on <network>". Use the exact
network name the wallet shows, so the donor picks the right one.
