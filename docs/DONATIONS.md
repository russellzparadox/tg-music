# Donations and supporter codes

Donations are crypto only (USDT or USDC). The wallets are in `support/donate.json`
(see `support/README.md`). A donor who wants ads gone gets a **supporter code**,
either by themselves from the claim page (Cloudflare Worker in `cloudflare/`,
see below) or from the owner. The app checks the code offline with a public
key.

The public key is already in `lib/support/supporter_key.dart`. The matching
signing key is the `SUPPORTER_SIGNING_KEY` secret.

## Claim page (automatic codes)

The Worker in `cloudflare/` lets a donor paste the transaction hash of a USDT
or USDC donation (BNB Smart Chain or Ethereum, at least 2 USD) and get a code at
once. It checks the transaction on public RPC endpoints, so nothing is stored.

Owner setup, once:

1. In Cloudflare, create an API token (My Profile > API Tokens > "Edit
   Cloudflare Workers" template) and note the Account ID.
2. In GitHub (Settings > Secrets and variables > Actions) add these repository
   secrets:
   - `CLOUDFLARE_API_TOKEN`
   - `CLOUDFLARE_ACCOUNT_ID`
   - `SUPPORTER_SIGNING_KEY` (the private key whose public half is in the app)
3. Run the **Deploy support worker** workflow (or push a change in
   `cloudflare/` to `main`). Without the two Cloudflare secrets the job skips
   with a notice. The workflow also pushes `SUPPORTER_SIGNING_KEY` into the
   worker as a Worker secret.
4. Open the worker URL (`https://tg-music-support.<subdomain>.workers.dev`, shown
   in the deploy log) and put it in `support/donate.json` as `"claimUrl"`.
   Commit to `main`. The Support screen then shows "Already donated? Get your
   code". Settings such as the minimum amount are in `cloudflare/wrangler.toml`.

## One-time setup (owner), if you need a new key pair

1. Create the key pair on your own computer:

   ```
   dart pub get
   dart run tool/gen_supporter_keys.dart
   ```

   It prints two lines: `SUPPORTER_SIGNING_KEY=...` (secret) and
   `SUPPORTER_PUBLIC_KEY=...` (public).

2. Save **SUPPORTER_SIGNING_KEY** as a GitHub Actions secret of the same name
   (Settings > Secrets and variables > Actions). Keep an offline copy. If it is
   lost, no new codes can be made, and changing the key means every existing
   code stops working.
   Do not commit it or paste it anywhere else.

3. Save **SUPPORTER_PUBLIC_KEY** as a GitHub Actions secret too. The release
   workflow passes it to the app as a dart-define. (Alternatively, paste it into
   `lib/support/supporter_key.dart` in place of the placeholder and commit that.)

4. Clear the terminal history of step 1 if you ran it in a shared shell.

## Making a code

1. Open the Actions tab, choose **Supporter code**, click **Run workflow**, and
   type the donor's nickname in `label` (optional).
2. The code appears only in the run's **job summary**, which is masked in the logs
   and is not saved as an artifact. Copy it, send it to the donor, and do not
   keep it anywhere public.

The code looks like `TGM1-<payload>-<signature>`. Case, spaces and dashes do
not matter. Donors type it into Settings > Remove ads > Support the app >
"Supporter code".

## What a supporter gets

- No ads: no house cards and no network requests. The Adivery SDK is never
  started on that phone.
- The Settings row says "Thanks for supporting!".

A code is stored on the phone once it is accepted, so it works forever and
offline. The check is done on the phone, so someone who edits the app's stored
data could skip it. That is accepted: the goal is to thank donors, not to stop
determined tampering.

## Local use

```
SUPPORTER_SIGNING_KEY=... dart run tool/make_supporter_code.dart --label Dana
```

The release build needs the public key too:

```
flutter build apk --dart-define=SUPPORTER_PUBLIC_KEY=...
```
