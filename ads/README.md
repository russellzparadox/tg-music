# Sponsored cards (house feed)

`sponsored.json` is the list of small sponsor cards shown in the player's
Now Playing screen. The app reads it from GitHub, so you can add, change or
remove a card by committing to `main`. No app update is needed.

The file is empty on purpose (`"cards": []`), so nothing shows until you add a
card.

## How it works

- The app fetches `https://raw.githubusercontent.com/russellzparadox/tg-music/main/ads/sponsored.json`
  at most once every 6 hours, with a 10 second timeout.
- The last good copy is kept on the phone, so cards keep working offline.
- A broken file is ignored (the app keeps the last good copy). A single bad
  card is skipped; the others still load.
- Cards show only between their `startsAt` and `endsAt` dates.
- At most one card every 3 songs, at most 6 a day, never on the first song of
  an app session, never during the lyrics view or in the mini player.
- Users can hide a card, and can turn all cards off in Settings.

## Format

```json
{
  "version": 1,
  "cards": [ ]
}
```

Card fields:

| Field | Required | Notes |
| --- | --- | --- |
| `id` | no | Unique text. Defaults to the `url`. |
| `title` | yes | Up to 40 characters, longer text is cut. |
| `text` | yes | Up to 160 characters, longer text is cut. Shown in 2 lines. |
| `sponsorName` | yes | Up to 40 characters. Shown above the title. |
| `url` | yes | `https://` only. Opened when the button is tapped. |
| `buttonLabel` | no | Up to 20 characters. Default `Open`. |
| `imageUrl` | no | `https://` only. Small square thumbnail. |
| `startsAt` | no | ISO 8601 date/time, e.g. `2026-11-01T00:00:00Z`. |
| `endsAt` | no | ISO 8601 date/time. The card stops after this moment. |
| `weight` | no | Above 0, up to 100. Bigger means shown more often. Default 1. |
| `locales` | no | List of language codes such as `["en", "fa"]`. Omit for all. |
| `minAppVersion` | no | Such as `"0.4.0"`. Hidden in older app versions. |

JSON has no comments, so the example below is for reading only. Do not add it
to `sponsored.json`:

```jsonc
// Example card. Put only the object (not these comments) inside "cards".
{
  "id": "example-2026-11",
  "title": "Try Example Studio",
  "text": "Make your first podcast intro in five minutes. Free to start.",
  "sponsorName": "Example Studio",
  "url": "https://example.com/?ref=tgmusic",
  "buttonLabel": "Visit",
  "imageUrl": "https://example.com/logo-square.png",
  "startsAt": "2026-11-01T00:00:00Z",
  "endsAt": "2026-12-01T00:00:00Z",
  "weight": 2,
  "locales": ["en"],
  "minAppVersion": "0.4.0"
}
```

## Adding a card

1. Edit `ads/sponsored.json` and add your card object to the `cards` array.
2. Check it is valid JSON (for example, paste it into any JSON validator).
3. Commit and push to `main`.
4. Within 6 hours, phones pick it up (or immediately after the app is closed
   and reopened after the interval has passed).

## Rules for sponsors

- No pop-ups, no sound, no full-screen content, nothing that opens by itself.
- Links must lead to a page the user can understand before tapping.
- The app sends no personal data with the feed request.
