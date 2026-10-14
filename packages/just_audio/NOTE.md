# Vendored just_audio 0.10.6

Copy of just_audio 0.10.6 (BSD-3 license kept in LICENSE) with `example/` removed.

Changes (Android only), made for the app's "Stereo swipe effect":

- `StereoBalanceProcessor.java`: a media3 `BaseAudioProcessor` that applies a
  left/right balance (-1..1) to 16-bit and float PCM stereo; other formats pass
  through. Changes are slewed per sample to avoid clicks. The target balance is
  a static value shared by all player instances.
- `AudioPlayer.java`: the `DefaultRenderersFactory` is subclassed to override
  `buildAudioSink`, building the usual `DefaultAudioSink` plus the processor.
  Audio session id handling (Equalizer, LoudnessEnhancer) is unchanged.
- `JustAudioPlugin.java`: registers MethodChannel
  `com.ryanheise.just_audio.balance` with `setBalance(double)`.

Why: just_audio has no pan/balance API, and the app pans the audio while the
user drags the track card. Note: the processor does not run when ExoPlayer uses
audio offload (no PCM passes through the app).
