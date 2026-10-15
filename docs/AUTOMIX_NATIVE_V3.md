# AutoMix native v3: sample-timed automation, generated DJ sounds, alignment

Files: `packages/just_audio/android/src/main/java/com/ryanheise/just_audio/`
(`MixFxProcessor.java`, `JustAudioPlugin.java`, `AudioPlayer.java`,
`MainMethodCallHandler.java`, new `MixTimedAudioSink.java`). media3 is 1.4.1.
Reference sources of media3 1.4.1 (DefaultAudioSink, ForwardingAudioSink,
NoSampleRenderer, BaseAudioProcessor) can be fetched from
`https://raw.githubusercontent.com/androidx/media/1.4.1/libraries/...`.

Why: today every fx command starts when it reaches the processor, but the
processor runs ~250 ms ahead of what is heard (the AudioTrack buffer), so
swaps land late and off the beat. And the hand-off between the two players is
aligned from Dart's position estimates, which are tens of ms off, so the two
copies of the song flam ("millisecond lag"). v3 fixes both natively.

## 1. Content time of every processed frame

The processor must know the media position (ms of the song) of each frame it
processes.

- New `MixTimedAudioSink extends ForwardingAudioSink` wrapping the
  `DefaultAudioSink` built in `AudioPlayer.ensurePlayerInitialized`. Overrides:
  - `setOutputStreamOffsetUs(long)`: store the offset in the player's shared
    timebase, then super.
  - `flush()`: mark the timebase "needs base", then super.
  - `handleBuffer(buffer, presentationTimeUs, count)`: if "needs base", store
    `baseUs = presentationTimeUs - outputStreamOffsetUs`, clear the flag (on
    the first call; a buffer that is retried has the same pts), then super.
  - Also mark "needs base" in `configure(...)` and `reset()`.
  Check in DefaultAudioSink 1.4.1 that `presentationTimeUs` passed to
  `handleBuffer` and the offset given to `setOutputStreamOffsetUs` are in the
  same time base (so `pts - offset` is the media position). If the sink
  already subtracts it, use pts as is. Document what you found in a comment.
- Timebase lives in a static per-player-id object (like `State`), fields
  volatile: `long offsetUs`, `long baseUs` (Long.MIN_VALUE = unknown),
  `boolean needsBase`, plus `long insertedUs`, `long droppedUs` (section 4).
- `MixFxProcessor` counts input frames since its last `onFlush`/`onConfigure`
  (`framesSinceFlush`). Content time of a frame:
  `baseUs + framesSinceFlush * 1e6 / sampleRate` (our processor runs before
  the speed processor, so input frames are media time). Unknown while
  `baseUs` is unknown. Snapshot `baseUs` at the start of each queueInput.
  Note: the sink flushes the processing pipeline inside its own `flush()`, so
  processor flush and "needs base" happen together.

## 2. Scheduled commands

Every command may carry `atUs` (content time of this player; Long.MIN_VALUE
= now, the current behaviour).

- Commands still arrive through the concurrent queue. In `drainCommands`,
  immediate ones apply as today; timed ones go into a playback-thread-only
  list sorted by `atUs`.
- In `queueInput`, per frame: while the earliest pending command has
  `atUs <= frameContentUs`, start it. If it is already late when first seen
  (`frameContentUs - atUs > 0` at the first frame of a buffer), start the ramp
  with its position advanced by the lateness in samples (past the end ->
  jump to target). `step` shape: same rule (hold time counts from atUs).
- While the content time is unknown, timed commands wait.
- The cheap neutral pass-through path is only allowed when there is no pending
  command due inside this buffer and no active sound voice (section 3).
  Compute the buffer's content time range once to decide.
- `reset(id, rampMs)` also drops all pending timed commands and pending sound
  voices, and fades active voices out over max(rampMs, 10 ms).
- New `clear(id)`: drops pending timed commands and not-yet-started voices,
  fades active voices out over 15 ms. Parameter values are left as they are.
- Seeking (flush) keeps pending commands (the Dart side clears explicitly).

## 3. Generated DJ sounds (synthesised, no assets)

New command `sfx(id, kind, atUs, lengthMs, gain)`: a voice that starts when
the frame content time reaches `atUs` (late start: skip into it by the
lateness), lasts `lengthMs`, peak level `gain` (0..1, clamp). Voices are mixed
in AFTER gain, filters and echo, so they are not affected by the song's
automation (the song can be cut to 0 while an impact rings). Same signal in
both channels except noise, which uses an independent generator per channel
for width. Up to 4 voices at once (drop the oldest). Use a fast xorshift
noise and simple biquads (reuse the `Biquad` class, its own instance per voice
and channel). Envelopes must start and end at zero (no clicks: at least 3 ms
attack and release). Kinds (L = length, t = 0..1 progress):

- `riser`: white noise through a band-pass (Q ~ 1.5) whose centre sweeps
  exponentially 300 Hz -> 9 kHz over L, plus a sine whose pitch sweeps
  exponentially 220 Hz -> 880 Hz at 0.25 of the noise level. Amplitude
  envelope t^2.2, peak at the end, 4 ms release. Output peak = gain * 0.30.
- `swell` (reverse cymbal): white noise high-passed at 5 kHz (2nd order) and
  low-passed at 14 kHz, amplitude envelope (exp(4t) - 1) / (exp(4) - 1), cut
  off with a 3 ms release exactly at L. Peak = gain * 0.25.
- `impact`: three layers summed:
  - sub boom: sine, frequency gliding exponentially 72 Hz -> 36 Hz over the
    first 350 ms then held, amplitude exp(-t_s / 0.45 s), 2 ms attack;
    level 0.55.
  - crash: white noise high-passed at 3.5 kHz, amplitude exp(-t_s / 0.7 s),
    1 ms attack; level 0.16.
  - thump: white noise low-passed at 1.2 kHz, amplitude exp(-t_s / 0.035 s);
    level 0.30.
  Faded to zero over the last 30 ms of L. Overall times gain.
- `downlifter`: white noise through a low-pass sweeping exponentially
  9 kHz -> 250 Hz over L, amplitude (1 - t)^1.5 with 5 ms attack.
  Peak = gain * 0.25.

After mixing voices in, if |sample| > 0.9 apply a soft knee
(`0.9 + 0.1 * tanh((|v| - 0.9) / 0.1)` with sign) before quantising.

## 4. Frame shift (alignment)

New command `shift(id, ms)` (double, content ms; applied at the next
queueInput, immediately, not timed):
- `ms > 0`: output `round(ms * sr / 1000)` frames of silence before this
  buffer's audio (the song is delayed). Grow the output buffer accordingly.
  `insertedUs += ms * 1000`.
- `ms < 0`: drop that many input frames (spread across buffers if the buffer
  is shorter). They still count as content (framesSinceFlush advances).
  `droppedUs += |ms| * 1000`.
- `insertedUs`/`droppedUs` reset on flush.
- The silence and the dropped frames bypass all processing (filters keep their
  state; the song's gain is usually 0 when Dart shifts).

## 5. Heard position (clock)

New channel method `clock({ids: [String]})` returning
`Map<String, Map<String, Object>>`: for each id that is a live player,
`{"posMs": double, "playing": bool}`, where posMs is the player's
`ExoPlayer.getCurrentPosition()` (on the platform thread, all ids read back
to back) corrected for shifts: `pos - insertedUs/1000 + droppedUs/1000`.
MainMethodCallHandler owns the `players` map: add a package-private accessor
(e.g. `AudioPlayer getPlayer(String id)`) and give AudioPlayer a
package-private `long rawPositionMs()` and `boolean isPlayingNow()` (null
player -> skip that id). JustAudioPlugin needs the handler reference (it
already has `methodCallHandler`).

## 6. Channel protocol (`com.ryanheise.just_audio.mixfx`)

- `automate {id, param, target, rampMs, shape, atMs?}` and
  `automateMany {id, steps: [ {param, target, rampMs, shape, atMs?} ]}`.
  `atMs` is a double (content ms); absent or null = immediate.
- `reset {id, rampMs}`
- `clear {id}`
- `sfx {id, kind, atMs, lengthMs, gain}`
- `shift {id, ms}`
- `clock {ids}` -> map as above.

Keep everything that works today working (immediate automation, reset,
balance, removal on dispose). Keep the existing comment style. No new
dependencies.
