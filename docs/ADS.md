# Ads in the player

Now Playing can show one small card between the message text and the
transport. There are two sources, and both use the same card, caps and
setting:

1. **Adivery native ads** (an Iranian ad network), requested from the SDK only
   when a card is due for that song.
2. **House feed**: sponsor cards you sell directly, in `ads/sponsored.json`
   (see `ads/README.md`). This is also the fallback when the network is off.

Nothing is shown in the mini player, the lyrics view, on the first song of an
app session, or more than once every 3 songs (at most 6 a day). The setting
Donating (see section 5) turns everything off at once.

## 1. Adivery account and keys

1. Sign up as a publisher at the Adivery publisher panel (adivery.com).
2. Create an **app** for TG Music (Android). Copy its **app id**.
3. In the same app, create a **native** placement. Copy its **placement id**.
4. Add both to the GitHub repository secrets (Settings > Secrets and
   variables > Actions):

| Secret | Passed as | Meaning |
| --- | --- | --- |
| `ADIVERY_APP_ID` | `--dart-define=ADIVERY_APP_ID=...` | The app id |
| `ADIVERY_NATIVE_PLACEMENT_ID` | `--dart-define=ADIVERY_NATIVE_PLACEMENT_ID=...` | The native placement id |

The release workflow (`.github/workflows/build-apk.yml`) writes both into
`dart_defines.json`. If a secret is not set, its value is empty, and the
network is off: no SDK call is made, and only the house feed is used.

For a local build:

```
flutter build apk --dart-define=ADIVERY_APP_ID=... --dart-define=ADIVERY_NATIVE_PLACEMENT_ID=...
```

The Tapsell names (`TAPSELL_APP_ID`, `TAPSELL_NATIVE_ZONE_ID`) were not used: Tapsell Plus
could not be resolved with the app's current `webview_flutter` version, so the
Adivery plugin (`adivery`, Maven artifact `com.adivery:sdk`) is used instead.

### How the network is used

- The SDK is initialised lazily, on the first network request. Never at startup.
- A request is made only when the picker has chosen the network slot for the
  song that is playing, and the request times out after 10 seconds.
- **Impressions**: the Adivery SDK records the impression itself when the ad
  loads. We therefore request an ad only when it is shown right away.
- **Clicks**: tapping the card's button calls the SDK's own click call
  (`recordClick`), as Adivery requires. The SDK opens the advertiser's page.
  Verify this on a device before going live: the landing page is opened by the
  SDK, not by the app.
- A failed or empty request shows no card, and the song is logged in
  Diagnostics under the `ads` tag.

### Privacy note

The Adivery SDK collects device and ad-analytics data as an ad SDK does. The
house feed sends nothing. The Settings wording therefore no longer says "No tracking". Check the
store's data-safety form matches this before release.

## 2. Android

- The `adivery` plugin brings `com.adivery:sdk:4.9.0` from Maven Central. The
  app's Gradle already includes Maven Central, so no extra repository is needed.
- The SDK's own manifest adds the permissions it needs (internet, network
  state, and the ad-id permission). The app already declares INTERNET and
  ACCESS_NETWORK_STATE.
- If the build reports that the SDK's `minSdk` is higher than the app's,
  raise `minSdk` in `android/app/build.gradle.kts`.
- No application id meta-data is needed (that is AdMob, which is not used).

## 3. House feed

See `ads/README.md`. In short: edit `ads/sponsored.json` on `main` and the
app picks it up within 6 hours. Cards are cached on the phone, and the file is
read only when the player opens.

## 4. Where the code lives

| File | What it does |
| --- | --- |
| `lib/ads/sponsored.dart` | Card model, parser, house feed source and cache, picker (caps, dates, weights) |
| `lib/ads/network_source.dart` | Adivery client (lazy init, timeouts) and the network source that maps an ad to a card |
| `lib/ads/sponsored_providers.dart` | Riverpod providers: setting, sources, pool |
| `lib/ads/sponsored_card_view.dart` | The card, the link opener and the slot in Now Playing |
| `lib/ui/screens/now_playing_screen.dart` | Places the slot under the message text |
| `lib/ui/screens/settings_screen.dart` | "Remove ads" / "Thanks for supporting!" rows |
| `lib/support/*` | Donation wallets, Support screen, supporter codes and key |

## 5. Supporters

Donating removes all ads. A supporter code (see docs/DONATIONS.md) is checked
offline. Once it is accepted, no house cards are shown, no network request is
made, and the Adivery SDK is never started on that phone. The "Show sponsored
cards" switch was replaced by a "Remove ads" row (hidden when there are no
donation wallets), which opens the Support screen.

## 6. Wording

The "Why am I seeing this?" dialog says that house cards are sold directly by
the developer, and that "Ad" cards come from the Adivery network, which may use
device data for ads under its privacy policy. The Settings row no longer says
"No tracking", because the network SDK does collect ad data.
