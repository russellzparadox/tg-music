# AutoMix spec

Goal: songs flow into each other like a DJ mix, in the spirit of Apple Music's AutoMix. Instead of a gap or a plain fade, the app:
- picks good exit and entry points;
- overlaps the two songs;
- matches their tempo when the tempos are close;
- blends them on the beat.

Apple uses server-side machine learning, including stem separation. That is out of reach here. This spec gets as close as on-device signal analysis allows.

## User-facing

Settings › Playback "Fade between songs" becomes **"Song transitions"**, with these options:
- Off
- Crossfade 2 s
- Crossfade 4 s
- Crossfade 8 s
- **AutoMix**

AutoMix is the new default only if the user never changed the setting. Keep the saved value otherwise. The old saved key `fade_between_songs_seconds` stays readable, and AutoMix is stored as `-1`.

Rules:
- AutoMix applies only to automatic advances to the next track, never to taps, skips or repeat-one.
- It needs both songs on disk. Download-ahead normally ensures this.
- When analysis is missing or a song is not local, the transition falls back to the 4 s crossfade, or to the user's crossfade length if they had one set.
- The now-playing screen shows a small "AutoMix" chip while a mix is in progress. This is optional polish.

## Part A: analysis (Kotlin + Dart data)

`TrackAnalyzer` in Kotlin works on channel `com.amirhosin.tg_music/analysis`, method `analyze({path})`, and runs on a background thread.

### Decoding
- Decode with MediaExtractor and MediaCodec to 16-bit PCM.
- Downmix to mono and decimate to about 11025 Hz.
- Cap the analysis at 12 minutes of audio.

### Measurements

**Frames.** Hop 512 samples (about 46 ms). For each frame compute:
- RMS energy;
- a spectral-flux onset strength. A simple FFT of 1024 points is fine, and so is the energy-difference onset of half-wave-rectified band energies.

**BPM.**
- Autocorrelate the onset envelope over lags covering 70 to 180 BPM.
- Fold the result into the 80–160 BPM range.
- `bpmConfidence` (0..1) is the peak sharpness: the peak relative to the mean.

**Beat grid.** Report the phase as `firstBeatMs`, the best-aligned offset of the onset envelope with the beat period. Return `beatMs` (the period).

**Silence trimming.**
- `startMs` is the first frame above -45 dBFS RMS.
- `endMs` is the last such frame.

**Intro and outro.**
- `introEndMs` is where the smoothed energy (4 s window) first reaches 70% of the song's median loud energy.
- `outroStartMs` is the last point after which the smoothed energy stays below 70% of the median until `endMs`.
- Clamp both to sensible ranges: the intro to at most 40% of the song and the outro to the last 45%.

**Loudness.** `loudnessDb` is the integrated RMS in dBFS of the loud part.

### Output and storage
- The result is a map. Any failure returns an error, and the Dart side treats that as "no analysis".
- Dart side:
  - `lib/audio/track_analysis.dart`: the model and its JSON.
  - `TrackAnalysisDao`: table `track_analysis` (`track_id` PK, `json`, `analyzed_at`, `version`), added in schema v4 with a migration.
  - `AnalysisService`: analyzes local files lazily. That means the current track, the next 2 in play order, and anything downloaded in the background. Only one analysis runs at a time, at low priority. It is skipped in tests via an injectable analyzer.
- Re-analyze when the stored `version` is older than the code's version.

## Part B: mix engine (Dart, player)

Pure planning function `planTransition(outgoing, incoming, outAnalysis, inAnalysis)` returns `TransitionPlan`:

**Mix length.**
- Default is 8 bars (32 beats).
- Shorten to 4 bars if either song's `bpmConfidence` is below 0.35 or the BPMs are not compatible.
- Clamp to between 6 s and 20 s, and to at most 25% of either song.

**Tempo match.**
- BPMs are compatible if the ratio, or the ratio ×2 or ÷2, is within ±6%.
- Then the incoming song starts at `speed = outBpm/inBpm` (folded), and the speed ramps back to 1.0 over the 8 bars after the overlap ends.
- Pitch is preserved, because just_audio speed keeps pitch.
- With no match, play at speed 1.0 and use the shorter mix.

**Exit point (`outStartMs`).**
- Normally `outroStartMs` snapped to a bar boundary (4 beats) of the outgoing grid.
- It must be at least the mix length before `endMs`. If the outro is too short, use `endMs - mixLength` snapped to a beat.

**Entry point (`inStartMs`).**
- The incoming song's `startMs` snapped to its first beat at or after it.
- If its intro is long and quiet, it may start later, at `introEndMs - mixLength`, snapped to a bar. It never skips more than 30 s.

**Volume curves.** Equal-power curves: `outVol = cos(t·π/2)` and `inVol = sin(t·π/2)` over the overlap. The outgoing song holds full volume for the first 25% of the overlap, which gives a smoother "bass swap" feel without EQ.

**Loudness.** Set the incoming song's volume trim from the `loudnessDb` difference, at most ±6 dB. This multiplies with the existing ReplayGain or normalization factor. If normalization is on, rely on that instead.

### Execution
Reuse the swipe-preview handoff pattern (`preview_player.dart` and the commit logic in PlayerService):
1. While the outgoing song plays, a second lightweight player (the "mix deck", no audio_service, no focus) loads the incoming local file. It seeks to `inStartMs` and waits, paused, at speed.
2. When the main player's position reaches `outStartMs`, start the deck aligned to the beat. Use the position stream, with drift correction checked at about 20 Hz. If the drift is over 40 ms, nudge the deck's speed by up to 2% briefly. Never seek during the mix.
3. Drive both volumes from the plan every tick.
4. At the end of the overlap, hand off:
   - the queue index advances to the incoming song;
   - the main player loads the incoming file, seeks to the deck's position plus about 80 ms latency compensation, and plays at the deck's speed;
   - a quick 120 ms crossfade runs from deck to main, then the deck is released.
   - The play recorder, `_userPicked = false`, download-ahead, covers and the notification all update as a normal auto-advance does.
5. After the handoff, the main player continues the speed ramp back to 1.0.

### Cancellation
- Any user action during the mix (pause, seek, skip, tap a song, queue edit, swipe preview) cancels it. Release the deck, restore the main player's volume and speed, and act normally.
- Pausing mid-mix pauses both. Resuming continues the mix. This is optional; cancelling is acceptable.
- Errors on the deck log and fall back to a normal advance at the song's end.

Keep the existing crossfade code path for the Crossfade options.

### Tests
Unit-test `planTransition` with these cases:
- compatible BPM;
- half or double tempo;
- incompatible BPM;
- short outro;
- long intro;
- low confidence.

Test the engine with fake voices: start time, volume ramps, the handoff advances the index once, cancel on skip, and fallback without analysis.

## Addendum 1: DJ mode and choosing the next song (user request)

### Mix style
A setting with two values; the default is DJ:
- **Smooth** mixes at the song's end, as described above.
- **DJ** may leave the outgoing song at any phrase boundary and enter the incoming song at any phrase boundary, the way a DJ does.

### Analysis additions (Part A)
These are bumped in analysis version 2.

**`phrases`.** A list of `{startMs, energy}` at phrase boundaries:
- a phrase is 8 bars (32 beats) on the beat grid, falling back to 16 s chunks when the BPM confidence is low;
- `energy` is the mean smoothed RMS of that phrase, normalised 0..1 to the song's loud median.

**`key`.** Estimate the key from a 12-bin chroma (FFT magnitude folded to pitch classes, about 50 Hz to 5 kHz) correlated with Krumhansl major and minor profiles:
- `keyIndex` runs 0–23, where 0–11 are major keys C..B and 12–23 are minor keys C..B;
- `keyConfidence` runs 0..1.

The Dart model also offers `camelot` (for example "8A") for display and debugging.

### Planner additions (Part B)
`planTransition` in DJ mode works like this:
1. **Exit candidates.** Phrase boundaries of the outgoing song from max(60 s, 45% of its length) through the outro. Prefer:
   - a drop in energy at the boundary (the end of a chorus going into a breakdown or outro);
   - boundaries at least 16 bars into the song.
2. **Entry candidates.** Phrase boundaries of the incoming song in its first 50%, including its start and `introEndMs`. Prefer entries whose first phrase energy is close to the outgoing exit energy. A quiet intro under a loud outro is fine at a lower weight.
3. **Scoring.** Score each pair on:
   - BPM compatibility, the strongest weight;
   - key compatibility on the Camelot wheel (same key, ±1 step, or relative major/minor), only when both key confidences are at least 0.4;
   - energy continuity;
   - a penalty for cutting more than 60% of the outgoing song;
   - a penalty for skipping more than 45 s of the incoming song.

   Pick the best pair. If nothing scores above a threshold, fall back to the Smooth plan.
4. **Clamps.** A DJ exit must leave the outgoing song after at least 60 s of play, so short listens never feel cut.
5. **Overlap length.** Vary the overlap with the scores: 16 bars when everything matches, 8 normally, 4 when the match is weak.

### Next song
A setting with two values; the default is "Follow my queue":
- **Follow my queue** mixes into whatever comes next in the queue.
- **Let AutoMix choose** picks the best match for the transition each time.

`NextTrackPicker` works like this:
- **Candidates.** Downloaded, usable and analysed songs that are not hidden and were not played in the last 2 hours, from the current queue's remaining songs plus the whole library.
- **Score.** The best transition score from the planner, plus:
  - a small bonus for the same artist or genre, kept under a cap so the mix does not get stuck on one artist;
  - a small bonus for liked songs;
  - a little random jitter, so the mix is not deterministic.
- **Placing the pick.** Insert the chosen song as next in the queue, the same way "Play next" does, so the user sees it there.
- **Timing.** Pick during the current song, at least mix length + 20 s before the exit, so the deck can prepare.
- **Library too small.** If fewer than 3 candidates qualify, follow the queue.

The analysis service should analyse downloaded songs in the background, a few at a time while idle or charging, so the pool grows.

### UI
- The "Song transitions" sheet shows AutoMix options when AutoMix is selected: Mix style (Smooth or DJ) and Next song (Follow my queue or Let AutoMix choose).
- The queue screen labels an AutoMix-chosen song with a small "AutoMix pick" tag.
